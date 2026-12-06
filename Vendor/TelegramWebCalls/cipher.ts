// Adapted from Telegram Web A phoneCallState.ts at the commit in UPSTREAM.
// TDLib owns DH validation and supplies the established key; WebCrypto provides AES-CTR/SHA-256.
import { gunzipSync, gzipSync } from 'fflate';
import { SctpSignaling, isSctpPacket } from './src/api/gramjs/methods/sctpSignaling';
import { concat, bufferFromUtf8, bufferToUtf8, compareBuffersConstantTime,
    readUint32BE, readUint32LE, writeUint32BE } from './src/util/encoding/buffer';
const MAX_SIGNALING_INPUT_BYTES = 1024 * 1024;
const MAX_SIGNALING_BODY_BYTES = 128 * 1024;
const MAX_SIGNALING_OUTPUT_BYTES = 2 * 1024 * 1024;
const GZIP_FOOTER_BYTES = 8, GZIP_SIZE_BYTES = 4;
const sha256 = async (data: Uint8Array) => new Uint8Array(await crypto.subtle.digest('SHA-256', data));
async function crypt(key: Uint8Array, iv: Uint8Array, data: Uint8Array) {
    const aes = await crypto.subtle.importKey('raw', key, { name: 'AES-CTR' }, false, ['encrypt']);
    return new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-CTR', counter: iv, length: 128 }, aes, data));
}
export class CallCipher {
    private sctp: SctpSignaling;
    private seq = 0;
    private maxInboundSeq = 0;
    private inboundSeqs = new Set<number>();
    private isDestroyed = false;
    private shouldUseSctp = true;
    private waitForState = Promise.resolve();
    constructor(private authKey: Uint8Array, private isOutgoing: boolean) {
        if (authKey.length !== 256) throw Error('Invalid call key');
        this.sctp = new SctpSignaling(isOutgoing);
    }
    destroy() { this.isDestroyed = true; this.authKey.fill(0); }
  private async calcKey(msgKey: Uint8Array, isClient: boolean) {
    if (!this.authKey) {
      throw new Error('Auth key unset');
    }

    const x = 128 + (this.isOutgoing !== isClient ? 8 : 0);
    const [sha256a, sha256b] = await Promise.all([
      sha256(concat(msgKey, this.authKey.slice(x, x + 36))),
      sha256(concat(this.authKey.slice(x + 40, x + 76), msgKey)),
    ]);

    return {
      key: concat(sha256a.slice(0, 8), sha256b.slice(8, 24), sha256a.slice(24, 32)),
      iv: concat(sha256b.slice(0, 4), sha256a.slice(8, 16), sha256b.slice(24, 28)),
    };
  }

  async encode(data: unknown) {
    if (!this.authKey) return undefined;

    const message = gzipSync(bufferFromUtf8(JSON.stringify(data)));
    const packet = new Uint8Array(4 + message.length);
    writeUint32BE(packet, ++this.seq);
    packet.set(message, 4);

    const x = 128 + (this.isOutgoing ? 0 : 8);
    const msgKeyLarge = await sha256(concat(this.authKey.slice(88 + x, 88 + x + 32), packet));
    const msgKey = msgKeyLarge.slice(8, 24);
    const { key, iv } = await this.calcKey(msgKey, true);
    const encrypted = await crypt(key, iv, packet);
    const body = concat(msgKey, encrypted);

    return this.shouldUseSctp ? this.sctp.wrapPayload(body) : Array.from(body);
  }

  async decode(data: number[]): Promise<any> {
    if (this.isDestroyed || data.length > MAX_SIGNALING_INPUT_BYTES) {
      return undefined;
    }

    if (!this.authKey) {
      await this.waitForState;
      if (this.isDestroyed || !this.authKey) {
        return undefined;
      }
      return this.decode(data);
    }

    const incoming = Uint8Array.from(data);
    const payloads = isSctpPacket(incoming) ? this.sctp.receive(incoming) : [];
    const bodies = payloads.length ? payloads : [incoming];
    const messages = [];
    for (const body of bodies) {
      const message = await this.decodeBody(body);
      if (message) {
        messages.push(message);
      }
    }

    if (messages.length > 1) {
      return messages;
    }

    return messages[0];
  }

  private async decodeBody(body: Uint8Array): Promise<any> {
    if (body.length < 21 || body.length > MAX_SIGNALING_BODY_BYTES) {
      return undefined;
    }
    const authKey = this.authKey;
    if (!authKey) {
      return undefined;
    }

    const msgKey = body.slice(0, 16);
    const encryptedData = body.slice(16);
    const { key, iv } = await this.calcKey(msgKey, false);
    const decrypted = await crypt(key, iv, encryptedData);

    const x = 128 + (this.isOutgoing ? 8 : 0);
    const msgKeyLarge = await sha256(concat(authKey.slice(88 + x, 88 + x + 32), decrypted));
    if (!compareBuffersConstantTime(msgKey, msgKeyLarge.slice(8, 24))) {
      return undefined;
    }

    if (decrypted.length < 4) {
      return undefined;
    }

    const inboundSeq = readUint32BE(decrypted);
    if (!this.shouldAcceptInboundSeq(inboundSeq)) {
      return undefined;
    }
    this.markInboundSeq(inboundSeq);

    const message = decrypted.slice(4);
    try {
      let payload = message;
      if (message[0] === 0x1F && message[1] === 0x8B) {
        if (message.length < GZIP_FOOTER_BYTES) return undefined;

        const outputLength = readUint32LE(message, message.length - GZIP_SIZE_BYTES);
        if (!outputLength || outputLength > MAX_SIGNALING_OUTPUT_BYTES) return undefined;

        // The extra byte detects output exceeding ISIZE even when the fixed buffer truncates it
        payload = gunzipSync(message, { out: new Uint8Array(outputLength + 1) });
        if (payload.length !== outputLength) return undefined;
      }
      return JSON.parse(bufferToUtf8(payload));
    } catch {
      return undefined;
    }
  }

  private shouldAcceptInboundSeq(seq: number) {
    return Boolean(seq && seq > this.maxInboundSeq - 64 && !this.inboundSeqs.has(seq));
  }

  private markInboundSeq(seq: number) {
    this.inboundSeqs.add(seq);
    if (seq > this.maxInboundSeq) {
      this.maxInboundSeq = seq;
    }

    const minSeq = this.maxInboundSeq - 64;
    this.inboundSeqs.forEach((item) => {
      if (item <= minSeq) {
        this.inboundSeqs.delete(item);
      }
    });
  }

  drainSignalingData() {
    if (!this.shouldUseSctp) {
      return [];
    }

    return this.sctp.drainPackets();
  }
}

