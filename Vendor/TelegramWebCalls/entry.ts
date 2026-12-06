import { joinPhoneCall, stopPhoneCall, processSignalingMessage, toggleStreamP2p,
    switchCameraInputP2p, getStreams } from './src/lib/vibecalls/phone/phoneCall';
import { CallCipher } from './cipher';
let cipher: CallCipher | undefined;
let queue = Promise.resolve();
let active = false;
let ready = false;
let pending: string[] = [];
const native = (type: string, data: unknown = {}) => {
    (window as any).webkit.messageHandlers.call.postMessage({ type, ...data as object });
};
const from64 = (s: string) => Uint8Array.from(atob(s), c => c.charCodeAt(0));
const to64 = (a: number[] | Uint8Array) => btoa(String.fromCharCode(...a));
function flush() {
    if (!active || !cipher) return;
    for (const packet of cipher.drainSignalingData()) native('signal', { data: to64(packet) });
}
function refreshVideos() {
    const streams = getStreams();
    const remote = document.getElementById('remote') as HTMLVideoElement;
    const local = document.getElementById('local') as HTMLVideoElement;
    const stream = streams?.video || streams?.presentation;
    if (stream && remote.srcObject !== stream) { remote.srcObject = stream; remote.play().catch(() => {}); }
    if (streams?.ownVideo && local.srcObject !== streams.ownVideo) {
        local.srcObject = streams.ownVideo; local.play().catch(() => {});
    }
    remote.style.visibility = stream?.getVideoTracks().some(t => t.enabled && t.readyState === 'live') ? 'visible' : 'hidden';
}
export async function start(params: any) {
    if (active) return;
    active = true; ready = false;
    try {
        cipher = new CallCipher(from64(params.key), params.outgoing);
        await joinPhoneCall(params.servers, message => {
            queue = queue.then(async () => {
                if (!active || !cipher) return;
                const packet = await cipher.encode(message);
                if (active && packet) native('signal', { data: to64(packet) });
                flush();
            }).catch(() => native('error'));
        }, params.outgoing, params.video, params.allowP2P, event => {
            if (!active) return;
            refreshVideos();
            if (event.connectionState) native('connection', { state: event.connectionState });
        });
        const streams = getStreams();
        if (!streams?.ownAudio?.getAudioTracks().some(t => t.enabled)) throw Error('Microphone unavailable');
        if (params.video && !streams?.ownVideo?.getVideoTracks().some(t => t.enabled)) throw Error('Camera unavailable');
        ready = true;
        for (const data of pending.splice(0)) receive(data);
        refreshVideos(); native('started');
    } catch { stop(); native('error'); }
}
export function receive(data: string) {
    if (!active || !cipher) return;
    if (!ready) { if (pending.length < 128) pending.push(data); else native('error'); return; }
    queue = queue.then(async () => {
        if (!active || !cipher) return;
        const messages = await cipher.decode(Array.from(from64(data)));
        if (!active) return;
        flush();
        for (const message of Array.isArray(messages) ? messages : [messages]) {
            if (message) await processSignalingMessage(message);
        }
        refreshVideos();
    }).catch(() => native('error'));
}
export async function mute(value: boolean) { await toggleStreamP2p('audio', !value); native('muted', { value }); }
export async function camera(value: boolean) {
    await toggleStreamP2p('video', value);
    const actual = getStreams()?.ownVideo?.getVideoTracks().some(t => t.enabled) || false;
    refreshVideos(); native('camera', { value: actual });
}
export async function flip() { await switchCameraInputP2p(); refreshVideos(); }
export function stop() {
    active = false; ready = false; pending = [];
    stopPhoneCall(); cipher?.destroy(); cipher = undefined;
    for (const id of ['remote', 'local']) (document.getElementById(id) as HTMLVideoElement).srcObject = null;
}
window.addEventListener('pagehide', stop);
(window as any).addEventListener('unhandledrejection', () => native('error'));
window.addEventListener('load', () => native('loaded'));
