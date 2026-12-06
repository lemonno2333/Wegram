var WegramCall = (() => {
  var __defProp = Object.defineProperty;
  var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
  var __getOwnPropNames = Object.getOwnPropertyNames;
  var __hasOwnProp = Object.prototype.hasOwnProperty;
  var __export = (target, all) => {
    for (var name in all)
      __defProp(target, name, { get: all[name], enumerable: true });
  };
  var __copyProps = (to, from, except, desc) => {
    if (from && typeof from === "object" || typeof from === "function") {
      for (let key of __getOwnPropNames(from))
        if (!__hasOwnProp.call(to, key) && key !== except)
          __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
    }
    return to;
  };
  var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);

  // entry.ts
  var entry_exports = {};
  __export(entry_exports, {
    camera: () => camera,
    flip: () => flip,
    mute: () => mute,
    receive: () => receive,
    start: () => start,
    stop: () => stop
  });

  // src/config.ts
  var DEBUG_CALLS = false;

  // src/util/debugConsole.ts
  function logDebugMessage(..._args) {
  }

  // src/lib/vibecalls/fallbackMedia.ts
  var silence = (ctx) => {
    const oscillator = ctx.createOscillator();
    const dst = oscillator.connect(ctx.createMediaStreamDestination());
    oscillator.start();
    return new MediaStream([Object.assign(dst.stream.getAudioTracks()[0], { enabled: false })]);
  };
  var black = ({ width = 640, height = 480 } = {}) => {
    const canvas = Object.assign(document.createElement("canvas"), { width, height });
    const ctx = canvas.getContext("2d");
    if (!ctx) throw Error("Cannot create canvas ctx");
    ctx.fillRect(0, 0, width, height);
    const stream = canvas.captureStream();
    return new MediaStream([Object.assign(stream.getVideoTracks()[0], { enabled: false })]);
  };

  // src/lib/vibecalls/sdp/common.ts
  function parseSdpSections(sdp) {
    return sdp.split(/\r?\nm=/).map((section, index) => index === 0 ? section : `m=${section}`).map((section) => {
      const lines = section.split(/\r?\n/).filter(Boolean);
      const kind = lines[0]?.match(/^m=([^\s]+)/)?.[1] || "session";
      const mid = lines.find((line) => line.startsWith("a=mid:"))?.slice("a=mid:".length);
      return { kind, lines, mid };
    });
  }
  function parseBundleMids(sdp) {
    const line = sdp.split(/\r?\n/).find((item) => item.startsWith("a=group:BUNDLE "));
    return line?.slice("a=group:BUNDLE ".length).split(" ").filter(Boolean);
  }
  function findSdpLineValue(sections, prefix, section) {
    if (section) {
      const sectionLine = section.lines.find((line) => line.startsWith(prefix));
      if (sectionLine) {
        return sectionLine.slice(prefix.length);
      }
      for (const item of sections) {
        if (item.kind !== "session") {
          continue;
        }
        const sessionLine = item.lines.find((line) => line.startsWith(prefix));
        if (sessionLine) {
          return sessionLine.slice(prefix.length);
        }
      }
      return void 0;
    }
    for (const item of sections) {
      const value = item.lines.find((line) => line.startsWith(prefix))?.slice(prefix.length);
      if (value) {
        return value;
      }
    }
    return void 0;
  }
  function getSdpDirection(section) {
    return section.lines.find((line) => {
      return line === "a=sendrecv" || line === "a=sendonly" || line === "a=recvonly" || line === "a=inactive";
    })?.slice(2);
  }
  function getSdpPort(section) {
    return Number(section.lines[0]?.split(" ")[1] || 0);
  }
  function parseFingerprints(sections) {
    const values = /* @__PURE__ */ new Map();
    sections.forEach((section) => {
      if (section.kind === "session") {
        return;
      }
      const fingerprint = findSdpLineValue(sections, "a=fingerprint:", section);
      if (!fingerprint) {
        return;
      }
      const [hash, value] = fingerprint.split(" ");
      const setup = findSdpLineValue(sections, "a=setup:", section) || "actpass";
      if (!hash || !value) {
        return;
      }
      values.set(`${hash}:${value}:${setup}`, {
        hash,
        setup,
        fingerprint: value
      });
    });
    return Array.from(values.values());
  }
  function parseSsrcGroups(section) {
    return section.lines.filter((line) => line.startsWith("a=ssrc-group:")).map((line) => {
      const [, value] = line.split(":");
      const [semantics, ...ssrcs] = value.split(" ");
      return {
        semantics,
        ssrcs: ssrcs.map(Number)
      };
    });
  }
  function parseSsrcs(section, shouldIncludeGroups = false) {
    const values = /* @__PURE__ */ new Set();
    section.lines.forEach((line) => {
      if (shouldIncludeGroups && line.startsWith("a=ssrc-group:")) {
        line.match(/\d+/g)?.forEach((value) => {
          values.add(Number(value));
        });
        return;
      }
      const match = line.match(/^a=ssrc:(\d+)/);
      if (!match?.[1]) {
        return;
      }
      values.add(Number(match[1]));
    });
    return Array.from(values);
  }
  function parseExtmaps(section) {
    return section.lines.filter((line) => line.startsWith("a=extmap:")).map((line) => {
      const [, rawId, uri] = line.match(/^a=extmap:(\d+)(?:\/[^\s]+)?\s(.+)$/) || [];
      if (!rawId || !uri) {
        throw Error("Failed parsing SDP RTP extension");
      }
      return {
        id: Number(rawId),
        uri
      };
    });
  }
  function parsePayloadTypes(section) {
    const payloadTypes = section.lines.filter((line) => line.startsWith("a=rtpmap:")).map((line) => {
      const [, rawId, name, rawClockrate, rawChannels] = line.match(/^a=rtpmap:(\d+)\s([^/]+)\/(\d+)(?:\/(\d+))?/) || [];
      if (!rawId || !name || !rawClockrate) {
        throw Error("Failed parsing SDP payload type");
      }
      return {
        id: Number(rawId),
        name,
        clockrate: Number(rawClockrate),
        channels: rawChannels ? Number(rawChannels) : 0
      };
    });
    payloadTypes.forEach((payloadType) => {
      const parameters = parsePayloadParameters(section, payloadType.id);
      const feedbackTypes = parseFeedbackTypes(section, payloadType.id);
      if (Object.keys(parameters).length) {
        payloadType.parameters = parameters;
      }
      if (feedbackTypes.length) {
        payloadType.feedbackTypes = feedbackTypes;
      }
    });
    return payloadTypes;
  }
  function summarizeSdp(sdp, shouldIncludeSsrcGroups = false) {
    return parseSdpSections(sdp).filter((section) => section.kind !== "session").map((section) => {
      const mLine = section.lines[0] || "";
      const parts = mLine.split(" ");
      return {
        kind: section.kind,
        mid: section.mid,
        port: getSdpPort(section),
        direction: getSdpDirection(section),
        payloads: parts.slice(3),
        ssrcs: parseSsrcs(section, shouldIncludeSsrcGroups)
      };
    });
  }
  function parsePayloadParameters(section, payloadId) {
    const parameters = {};
    const line = section.lines.find((item) => item.startsWith(`a=fmtp:${payloadId} `));
    const rawParameters = line?.slice(`a=fmtp:${payloadId} `.length);
    if (!rawParameters) {
      return parameters;
    }
    rawParameters.split(";").forEach((item) => {
      const trimmed = item.trim();
      const separatorIndex = trimmed.indexOf("=");
      if (separatorIndex === -1) {
        return;
      }
      const key = trimmed.slice(0, separatorIndex);
      const value = trimmed.slice(separatorIndex + 1);
      if (key && value) {
        parameters[key] = value;
      }
    });
    return parameters;
  }
  function parseFeedbackTypes(section, payloadId) {
    return section.lines.filter((line) => line.startsWith(`a=rtcp-fb:${payloadId} `)).map((line) => {
      const value = line.slice(`a=rtcp-fb:${payloadId} `.length);
      const [type, subtype] = value.split(" ");
      return {
        type,
        subtype: subtype || ""
      };
    });
  }

  // src/lib/vibecalls/utils.ts
  function p2pPayloadTypeToConference(p) {
    return {
      id: p.id,
      name: p.name,
      "rtcp-fbs": p.feedbackTypes,
      clockrate: p.clockrate,
      parameters: p.parameters,
      channels: p.channels
    };
  }
  var IS_SCREENSHARE_SUPPORTED = "getDisplayMedia" in (navigator?.mediaDevices || {});
  var IS_ECHO_CANCELLATION_SUPPORTED = navigator?.mediaDevices?.getSupportedConstraints().echoCancellation;
  var IS_NOISE_SUPPRESSION_SUPPORTED = navigator?.mediaDevices?.getSupportedConstraints().noiseSuppression;

  // src/lib/vibecalls/phone/phoneCall.ts
  var state;
  var dataChannelSignalingMessagePromise = Promise.resolve();
  var ICE_CANDIDATE_POOL_SIZE = 10;
  var DEFAULT_AUDIO_MID = "0";
  var DEFAULT_VIDEO_MID = "1";
  var DEFAULT_PRESENTATION_MID = "2";
  var DEFAULT_DATA_MID = "3";
  var DATA_CHANNEL_ID = 0;
  function getStreams() {
    return state?.streams;
  }
  function updateStreams() {
    state?.onUpdate({
      ...state.remoteMediaState,
      "@type": "updatePhoneCallMediaState"
    });
  }
  function logP2p(message, data) {
    if (!DEBUG_CALLS) return;
    const debugData = data || {};
    logDebugMessage("debug", `[PhoneCall][P2P] ${message}`, JSON.stringify(debugData), debugData);
  }
  function logP2pWarning(message, data) {
    const debugData = data || {};
    logDebugMessage("warn", `[PhoneCall][P2P] ${message}`, JSON.stringify(debugData), debugData);
  }
  function getUserStream(streamType, facing = "user") {
    if (streamType === "presentation") {
      return navigator.mediaDevices.getDisplayMedia({
        audio: false,
        video: true
      });
    }
    const audio = streamType === "audio" ? {
      echoCancellation: IS_ECHO_CANCELLATION_SUPPORTED ? true : void 0,
      noiseSuppression: IS_NOISE_SUPPRESSION_SUPPORTED ? true : void 0
    } : false;
    const video = streamType === "video" ? {
      facingMode: facing
    } : false;
    return navigator.mediaDevices.getUserMedia({ audio, video });
  }
  function getStreamTrack(stream) {
    return stream?.getTracks()[0];
  }
  function hasLiveTrack(stream) {
    return getStreamTrack(stream)?.readyState === "live";
  }
  function getSender(streamType) {
    if (!state) return void 0;
    if (streamType === "audio") return state.senders.audio;
    if (streamType === "video") return state.senders.video;
    return state.senders.presentation;
  }
  function getTransceiver(streamType) {
    if (!state) return void 0;
    if (streamType === "audio") return state.transceivers.audio;
    if (streamType === "video") return state.transceivers.video;
    return state.transceivers.presentation;
  }
  function setLocalVideoTransceiver(streamType, transceiver) {
    if (!state) return;
    if (streamType === "video") {
      state.transceivers.video = transceiver;
      state.senders.video = transceiver.sender;
    } else {
      state.transceivers.presentation = transceiver;
      state.senders.presentation = transceiver.sender;
    }
  }
  function setOwnStream(streamType, stream) {
    if (!state) return;
    if (streamType === "audio") {
      state.streams.ownAudio = stream;
    } else if (streamType === "video") {
      state.streams.ownVideo = stream;
    } else {
      state.streams.ownPresentation = stream;
    }
  }
  function getOwnStream(streamType) {
    if (!state) return void 0;
    if (streamType === "audio") return state.streams.ownAudio;
    if (streamType === "video") return state.streams.ownVideo;
    return state.streams.ownPresentation;
  }
  function getFallbackStream(streamType) {
    if (!state) return void 0;
    if (streamType === "audio") return state.silence;
    if (streamType === "video") return state.blackVideo;
    return state.blackPresentation;
  }
  async function switchCameraInputP2p() {
    if (!state || !state.facingMode) {
      return;
    }
    const sender = getSender("video");
    if (!sender) {
      logP2p("switch camera skipped: missing sender");
      return;
    }
    const nextFacingMode = state.facingMode === "environment" ? "user" : "environment";
    let newStream;
    try {
      newStream = await getUserStream("video", nextFacingMode);
      const newTrack = getStreamTrack(newStream);
      if (!newTrack) {
        stopStream(newStream);
        return;
      }
      const oldStream = state.streams.ownVideo;
      await sender.replaceTrack(newTrack);
      state.facingMode = nextFacingMode;
      state.streams.ownVideo = newStream;
      stopStream(oldStream, state.blackVideo);
      updateStreams();
      sendLocalMediaState();
    } catch {
      stopStream(newStream);
      logP2p("switch camera failed");
    }
  }
  async function toggleStreamP2p(streamType, value = void 0) {
    if (!state) return;
    const stream = getOwnStream(streamType);
    const track = getStreamTrack(stream);
    const sender = getSender(streamType);
    if (!track || streamType === "audio" && !sender) {
      logP2p("toggle skipped: missing track or sender", {
        streamType,
        track: summarizeTrack(track),
        hasSender: Boolean(sender)
      });
      return;
    }
    const shouldEnable = value === void 0 ? !track.enabled : value;
    try {
      let hasChanged = false;
      let shouldRenegotiate = false;
      if (shouldEnable && !track.enabled) {
        const facingMode = streamType === "video" ? state.facingMode || "user" : void 0;
        const newStream = await getUserStream(streamType, facingMode);
        const newTrack = getStreamTrack(newStream);
        if (!newTrack) {
          stopStream(newStream);
          return;
        }
        try {
          newTrack.onended = () => {
            void toggleStreamP2p(streamType, false);
          };
          let transceiver = getTransceiver(streamType);
          const shouldCreateVideoTransceiver = streamType !== "audio" && (!sender || !transceiver || transceiver.currentDirection === "stopped");
          if (shouldCreateVideoTransceiver) {
            transceiver = state.connection.addTransceiver(newTrack, {
              direction: "sendrecv",
              streams: [newStream]
            });
            setLocalVideoTransceiver(streamType, transceiver);
            shouldRenegotiate = true;
          } else {
            await sender.replaceTrack(newTrack);
          }
          if (transceiver && streamType !== "audio") {
            shouldRenegotiate ||= !transceiver.mid || transceiver.currentDirection === "inactive";
            transceiver.direction = "sendrecv";
          }
          setOwnStream(streamType, newStream);
        } catch (err2) {
          stopStream(newStream);
          throw err2;
        }
        hasChanged = true;
        if (streamType === "video") {
          state.facingMode = facingMode;
          state.isUpdatingExclusiveVideo = true;
          await toggleStreamP2p("presentation", false);
          state.isUpdatingExclusiveVideo = false;
        } else if (streamType === "presentation") {
          state.isUpdatingExclusiveVideo = true;
          await toggleStreamP2p("video", false);
          state.isUpdatingExclusiveVideo = false;
        }
      } else if (!shouldEnable && track.enabled) {
        const fallback = getFallbackStream(streamType);
        const fallbackTrack = getStreamTrack(fallback);
        if (!fallback || !fallbackTrack) {
          return;
        }
        if (!sender) {
          return;
        }
        try {
          await sender.replaceTrack(fallbackTrack);
        } catch (err2) {
          logP2p("toggle failed replacing stream with fallback", {
            error: err2 instanceof Error ? err2.message : String(err2),
            streamType
          });
          return;
        }
        stopStream(stream, fallback);
        setOwnStream(streamType, fallback);
        hasChanged = true;
      }
      if (!hasChanged) {
        return;
      }
      updateStreams();
      sendLocalMediaState();
      shouldRenegotiate = shouldRenegotiate && !state.isStarting && !state.isUpdatingExclusiveVideo && (streamType === "video" || streamType === "presentation");
      if (shouldRenegotiate) {
        void sendOffer();
      }
    } catch (err2) {
      logP2p("toggle failed", {
        streamType,
        shouldEnable,
        error: err2 instanceof Error ? {
          name: err2.name,
          message: err2.message
        } : String(err2)
      });
    }
  }
  async function joinPhoneCall(connections, emitSignalingData, isOutgoing, shouldStartVideo, isP2p, onUpdate) {
    const conn = new RTCPeerConnection({
      iceServers: buildIceServers(connections, isP2p),
      iceTransportPolicy: isP2p ? "all" : "relay",
      bundlePolicy: "max-bundle",
      rtcpMuxPolicy: "require",
      iceCandidatePoolSize: ICE_CANDIDATE_POOL_SIZE
    });
    const audioContext = new AudioContext();
    const silentStream = silence(audioContext);
    const blackVideo = black({ width: 640, height: 480 });
    const blackPresentation = black({ width: 640, height: 480 });
    const audioTrack = getStreamTrack(silentStream);
    if (!audioTrack) {
      throw Error("Failed creating phone call placeholder tracks");
    }
    const audioTransceiver = conn.addTransceiver(audioTrack, {
      direction: "sendrecv",
      streams: [silentStream]
    });
    const dataChannel = isOutgoing ? conn.createDataChannel("data", {
      id: DATA_CHANNEL_ID
    }) : void 0;
    const audio = new Audio();
    audio.autoplay = true;
    logP2p("join", {
      isOutgoing,
      shouldStartVideo,
      iceTransportPolicy: isP2p ? "all" : "relay",
      iceServers: connections.map((connection) => {
        return {
          isTurn: connection.isTurn,
          isStun: connection.isStun,
          port: connection.port
        };
      })
    });
    state = {
      audio,
      audioContext,
      connection: conn,
      emitSignalingData,
      isOutgoing,
      isStarting: true,
      handledRemoteExchangeIds: /* @__PURE__ */ new Set(),
      pendingCandidates: [],
      appliedRemoteExchangeIds: /* @__PURE__ */ new Set(),
      onUpdate,
      streams: {
        ownVideo: blackVideo,
        ownAudio: silentStream,
        ownPresentation: blackPresentation
      },
      remoteMediaState: {
        isBatteryLow: false,
        screencastState: "inactive",
        videoState: "inactive",
        videoRotation: 0,
        isMuted: true
      },
      blackVideo,
      blackPresentation,
      silence: silentStream,
      dataChannel,
      transceivers: {
        audio: audioTransceiver
      },
      senders: {
        audio: audioTransceiver.sender
      },
      exchangeId: Math.floor(Math.random() * 4294967295)
    };
    conn.onicecandidate = (event) => {
      if (!event.candidate || !state) {
        return;
      }
      const serializedCandidate = event.candidate.toJSON();
      const sdpString = normalizeCandidateComponent(serializedCandidate.candidate);
      if (!sdpString) {
        return;
      }
      state.emitSignalingData({
        "@type": "Candidates",
        exchangeId: state.pendingLocalExchangeId || state.localCandidateExchangeId,
        ufrag: serializedCandidate.usernameFragment || void 0,
        candidates: [{
          sdpString,
          sdpMid: serializedCandidate.sdpMid || void 0,
          sdpMLineIndex: serializedCandidate.sdpMLineIndex ?? void 0,
          usernameFragment: serializedCandidate.usernameFragment || void 0
        }]
      });
    };
    conn.onconnectionstatechange = () => {
      logP2p("connection state changed", {
        connectionState: conn.connectionState,
        iceConnectionState: conn.iceConnectionState,
        signalingState: conn.signalingState
      });
      onUpdate({
        "@type": "updatePhoneCallConnectionState",
        connectionState: conn.connectionState
      });
    };
    conn.ontrack = (event) => {
      if (!state) return;
      if (conn.iceConnectionState === "connected" || conn.iceConnectionState === "completed") {
        onUpdate({
          "@type": "updatePhoneCallConnectionState",
          connectionState: "connected"
        });
      }
      const stream = event.streams[0] || new MediaStream([event.track]);
      if (event.track.kind === "audio") {
        if (event.transceiver !== state.transceivers.audio) {
          state.transceivers.remoteAudio = event.transceiver;
        }
        state.audio.srcObject = stream;
        state.audio.muted = false;
        state.audio.setAttribute("playsinline", "true");
        state.audio.play().catch((err2) => {
          logP2p("audio playback failed", {
            error: err2 instanceof Error ? err2.message : String(err2)
          });
        });
        event.track.onunmute = () => {
          if (!state) return;
          state.audio.srcObject = stream;
          state.audio.play().catch((err2) => {
            logP2p("audio playback after unmute failed", {
              error: err2 instanceof Error ? err2.message : String(err2)
            });
          });
        };
        state.streams.audio = stream;
      } else if (event.transceiver === state.transceivers.remoteVideo || isRemoteContentTransceiver(event.transceiver, false)) {
        state.transceivers.remoteVideo = event.transceiver;
        state.remoteMediaState.videoState = "active";
        state.streams.video = stream;
      } else if (event.transceiver === state.transceivers.remotePresentation || isRemoteContentTransceiver(event.transceiver, true)) {
        state.transceivers.remotePresentation = event.transceiver;
        state.remoteMediaState.screencastState = "active";
        state.streams.presentation = stream;
      } else {
        logP2p("remote video track ignored: unknown transceiver", {
          track: summarizeTrack(event.track),
          mid: event.transceiver.mid
        });
      }
      updateStreams();
    };
    conn.oniceconnectionstatechange = () => {
      if (conn.iceConnectionState === "connected" || conn.iceConnectionState === "completed") {
        onUpdate({
          "@type": "updatePhoneCallConnectionState",
          connectionState: "connected"
        });
      }
      if (!state || !isOutgoing || conn.iceConnectionState !== "failed") {
        return;
      }
      logP2p("ICE restart requested");
      conn.restartIce();
      void sendOffer();
    };
    conn.ondatachannel = (event) => {
      if (event.channel.label === "data") {
        attachDataChannel(event.channel);
      }
    };
    if (dataChannel) {
      attachDataChannel(dataChannel);
    }
    await toggleStreamP2p("audio", true);
    if (shouldStartVideo) {
      await toggleStreamP2p("video", true);
    }
    if (state) {
      state.isStarting = false;
    }
    if (isOutgoing) {
      await sendOffer();
    }
  }
  function stopPhoneCall() {
    if (!state) return;
    stopStream(state.streams.ownVideo);
    stopStream(state.streams.ownPresentation);
    stopStream(state.streams.ownAudio);
    stopStream(state.blackVideo);
    stopStream(state.blackPresentation);
    stopStream(state.silence);
    state.dataChannel?.close();
    state.connection.close();
    state.audio.srcObject = new MediaStream();
    state.audioContext.close().catch(() => void 0);
    state = void 0;
  }
  function isRemoteContentTransceiver(transceiver, isPresentation) {
    if (!state || !transceiver.mid) {
      return false;
    }
    const [, mainVideoContent, presentationContent] = orderMediaContents(state.pendingRemoteNegotiation?.contents || []);
    const content = isPresentation ? presentationContent : mainVideoContent;
    return Boolean(content && state.pendingRemoteContentMids?.[content.ssrc] === transceiver.mid);
  }
  function buildIceServers(connections, isP2p) {
    const servers = [];
    connections.forEach((connection) => {
      const urls = [];
      if (connection.isTurn) {
        urls.push(buildIceServerUrl("turn", connection.ip, connection.port));
        if (connection.ipv6) {
          urls.push(buildIceServerUrl("turn", connection.ipv6, connection.port));
        }
      }
      if (isP2p && connection.isStun) {
        urls.push(buildIceServerUrl("stun", connection.ip, connection.port));
        if (connection.ipv6) {
          urls.push(buildIceServerUrl("stun", connection.ipv6, connection.port));
        }
      }
      if (!urls.length) {
        return;
      }
      servers.push({
        urls,
        username: connection.username,
        credential: connection.password
      });
    });
    return servers;
  }
  function buildIceServerUrl(protocol, host, port) {
    const formattedHost = host.includes(":") && !host.startsWith("[") ? `[${host}]` : host;
    return `${protocol}:${formattedHost}:${port}`;
  }
  function stopStream(stream, except) {
    if (!stream || stream === except) {
      return;
    }
    stream.getTracks().forEach((track) => {
      track.stop();
    });
  }
  function attachDataChannel(dataChannel) {
    if (!state) return;
    state.dataChannel = dataChannel;
    dataChannel.onopen = () => {
      sendLocalMediaState();
    };
    dataChannel.onclose = () => void 0;
    dataChannel.onerror = () => {
      logP2p("data channel error", {
        id: dataChannel.id,
        readyState: dataChannel.readyState
      });
    };
    dataChannel.onmessage = (event) => {
      if (typeof event.data !== "string") {
        logP2p("data channel non-string message", {
          dataType: typeof event.data
        });
        return;
      }
      let message;
      try {
        message = JSON.parse(event.data);
      } catch (err2) {
        logP2p("data channel message parse failed", {
          dataLength: event.data.length,
          dataType: typeof event.data,
          error: err2 instanceof Error ? err2.message : String(err2)
        });
        return;
      }
      enqueueDataChannelSignalingMessage(message).catch((err2) => {
        logP2p("data channel signaling message failed", {
          error: err2 instanceof Error ? err2.message : String(err2),
          messageType: message["@type"]
        });
      });
    };
  }
  function enqueueDataChannelSignalingMessage(message) {
    dataChannelSignalingMessagePromise = dataChannelSignalingMessagePromise.catch(() => void 0).then(() => processSignalingMessage(message));
    return dataChannelSignalingMessagePromise;
  }
  function sendLocalMediaState() {
    if (!state || state.dataChannel?.readyState !== "open") return;
    const ownAudioTrack = getStreamTrack(state.streams.ownAudio);
    const ownVideoTrack = getStreamTrack(state.streams.ownVideo);
    const ownPresentationTrack = getStreamTrack(state.streams.ownPresentation);
    const message = {
      "@type": "MediaState",
      videoRotation: 0,
      muted: !ownAudioTrack?.enabled,
      lowBattery: false,
      videoState: ownVideoTrack?.enabled ? "active" : "inactive",
      screencastState: ownPresentationTrack?.enabled ? "active" : "inactive"
    };
    state.dataChannel.send(JSON.stringify(message));
  }
  function getMediaMids() {
    if (!state) {
      return {
        audio: DEFAULT_AUDIO_MID,
        video: DEFAULT_VIDEO_MID,
        presentation: DEFAULT_PRESENTATION_MID,
        data: DEFAULT_DATA_MID
      };
    }
    const localDescriptionSdp = state.connection.localDescription?.sdp;
    const localDataMid = localDescriptionSdp ? parseSdpSections(localDescriptionSdp).find((section) => section.kind === "application")?.mid : void 0;
    return {
      audio: state.transceivers.audio.mid || DEFAULT_AUDIO_MID,
      video: state.transceivers.video?.mid || DEFAULT_VIDEO_MID,
      presentation: state.transceivers.presentation?.mid || DEFAULT_PRESENTATION_MID,
      data: localDataMid || DEFAULT_DATA_MID
    };
  }
  function sendLocalDescription(description, exchangeId) {
    if (!state || !description?.sdp) return;
    const contents = parseMediaContents(description.sdp, getMediaMids(), getActiveLocalMedia());
    const localExchangeId = exchangeId || String(++state.exchangeId);
    if (description.type === "offer") {
      state.pendingLocalContentMids = parseMediaContentMids(description.sdp, contents);
    }
    state.localCandidateExchangeId = localExchangeId;
    logP2p("send local negotiation", {
      exchangeId: localExchangeId,
      type: description.type,
      signalingState: state.connection.signalingState,
      contents: summarizeContents(contents),
      contentMids: state.pendingLocalContentMids,
      sdp: summarizeSdp(description.sdp),
      transceivers: summarizeTransceivers()
    });
    sendLocalSetup(description);
    state.pendingLocalExchangeId = localExchangeId;
    state.emitSignalingData({
      "@type": "NegotiateChannels",
      exchangeId: localExchangeId,
      contents
    });
  }
  function sendLocalMediaOffer() {
    if (!state?.connection.localDescription?.sdp) {
      return;
    }
    const { localDescription } = state.connection;
    const contents = parseMediaContents(localDescription.sdp, getMediaMids(), getActiveLocalMedia());
    if (!contents.length) {
      return;
    }
    const exchangeId = String(++state.exchangeId);
    state.pendingLocalExchangeId = exchangeId;
    state.localCandidateExchangeId = exchangeId;
    state.pendingLocalContentMids = parseMediaContentMids(localDescription.sdp, contents);
    logP2p("send local media negotiation", {
      exchangeId,
      type: localDescription.type,
      contents: summarizeContents(contents),
      contentMids: state.pendingLocalContentMids,
      sdp: summarizeSdp(localDescription.sdp),
      transceivers: summarizeTransceivers()
    });
    state.emitSignalingData({
      "@type": "NegotiateChannels",
      exchangeId,
      contents
    });
  }
  async function sendOffer() {
    if (!state || state.isMakingOffer || state.connection.signalingState === "closed") {
      return;
    }
    const { connection } = state;
    state.isMakingOffer = true;
    logP2p("create offer", {
      signalingState: connection.signalingState,
      transceivers: summarizeTransceivers()
    });
    try {
      const offer = await connection.createOffer();
      if (!state) {
        return;
      }
      const exchangeId = String(++state.exchangeId);
      state.localCandidateExchangeId = exchangeId;
      await connection.setLocalDescription(offer);
      sendLocalDescription(connection.localDescription || void 0, exchangeId);
    } catch {
      logP2p("create offer failed", {
        signalingState: connection.signalingState
      });
    } finally {
      if (state) {
        state.isMakingOffer = false;
      }
    }
  }
  async function applyRemoteNegotiation() {
    if (!state || !state.remoteSetup || !state.pendingRemoteNegotiation?.contents.length) {
      return;
    }
    if (state.isApplyingRemoteNegotiation) {
      logP2p("remote negotiation already applying", {
        exchangeId: state.pendingRemoteNegotiation.exchangeId
      });
      return;
    }
    const {
      connection,
      remoteSetup,
      pendingLocalExchangeId,
      pendingRemoteNegotiation
    } = state;
    const isAnswer = pendingRemoteNegotiation.exchangeId === pendingLocalExchangeId;
    if (isAnswer && connection.signalingState !== "have-local-offer") {
      logP2p("apply logical remote answer", {
        exchangeId: pendingRemoteNegotiation.exchangeId,
        signalingState: connection.signalingState,
        contents: summarizeContents(pendingRemoteNegotiation.contents)
      });
      state.pendingLocalExchangeId = void 0;
      state.pendingLocalContentMids = void 0;
      state.handledRemoteExchangeIds.add(pendingRemoteNegotiation.exchangeId);
      state.pendingRemoteNegotiation = void 0;
      return;
    }
    if (!isAnswer) {
      prepareTransceiversForRemoteOffer(pendingRemoteNegotiation.contents);
      state.pendingRemoteContentMids = buildRemoteContentMids(pendingRemoteNegotiation.contents);
    }
    const sdp = buildRemoteSdp(remoteSetup, pendingRemoteNegotiation.contents, isAnswer);
    logP2p("apply remote negotiation", {
      exchangeId: pendingRemoteNegotiation.exchangeId,
      type: isAnswer ? "answer" : "offer",
      signalingState: connection.signalingState,
      contents: summarizeContents(pendingRemoteNegotiation.contents),
      sdp: summarizeSdp(sdp),
      transceivers: summarizeTransceivers()
    });
    state.isApplyingRemoteNegotiation = true;
    try {
      if (!isAnswer && connection.signalingState === "have-local-offer" && !state.isOutgoing) {
        logP2p("rollback local offer for remote offer glare", {
          exchangeId: pendingRemoteNegotiation.exchangeId
        });
        await connection.setLocalDescription({ type: "rollback" });
        state.pendingLocalExchangeId = void 0;
      }
      if (isAnswer && connection.signalingState !== "have-local-offer") {
        logP2p("ignore remote answer in wrong signaling state", {
          exchangeId: pendingRemoteNegotiation.exchangeId,
          signalingState: connection.signalingState
        });
        return;
      }
      if (!isAnswer && connection.signalingState !== "stable") {
        logP2p("ignore remote offer in wrong signaling state", {
          exchangeId: pendingRemoteNegotiation.exchangeId,
          signalingState: connection.signalingState
        });
        return;
      }
      if (!isAnswer) {
        logP2p("prepared transceivers for remote offer", {
          exchangeId: pendingRemoteNegotiation.exchangeId,
          transceivers: summarizeTransceivers()
        });
      }
      if (isAnswer) {
        validateRemoteAnswerSdp(connection.localDescription?.sdp, sdp);
      }
      await connection.setRemoteDescription({ type: isAnswer ? "answer" : "offer", sdp });
      state.appliedRemoteExchangeId = pendingRemoteNegotiation.exchangeId;
      state.appliedRemoteExchangeIds.add(pendingRemoteNegotiation.exchangeId);
      state.appliedRemoteUfrag = remoteSetup.ufrag;
      logP2p("remote description applied", {
        exchangeId: pendingRemoteNegotiation.exchangeId,
        type: isAnswer ? "answer" : "offer",
        ufrag: remoteSetup.ufrag,
        signalingState: connection.signalingState,
        transceivers: summarizeTransceivers()
      });
      if (!isAnswer) {
        updateRemoteMediaStateFromOffer(pendingRemoteNegotiation.contents);
        await bindLocalAudioToSharedRemoteOffer();
      }
      await commitPendingIceCandidates();
      if (isAnswer) {
        state.pendingLocalExchangeId = void 0;
        state.pendingLocalContentMids = void 0;
      } else {
        const answer = await connection.createAnswer();
        if (!state) {
          return;
        }
        state.localCandidateExchangeId = pendingRemoteNegotiation.exchangeId;
        await connection.setLocalDescription(answer);
        const localDescription = connection.localDescription || void 0;
        const contents = localDescription?.sdp ? parseAnswerContents(localDescription.sdp, pendingRemoteNegotiation.contents, getMediaMids()) : [];
        updateRemoteMediaStateFromOffer(contents);
        logP2p("send local answer negotiation", {
          exchangeId: pendingRemoteNegotiation.exchangeId,
          contents: summarizeContents(contents),
          sdp: localDescription?.sdp ? summarizeSdp(localDescription.sdp) : void 0,
          transceivers: summarizeTransceivers()
        });
        sendLocalSetup(localDescription);
        state.emitSignalingData({
          "@type": "NegotiateChannels",
          exchangeId: pendingRemoteNegotiation.exchangeId,
          contents
        });
        if (shouldSendLocalOfferAfterRemoteAnswer()) {
          logP2p("send local media offer after remote answer", {
            exchangeId: pendingRemoteNegotiation.exchangeId,
            transceivers: summarizeTransceivers()
          });
          sendLocalMediaOffer();
        }
      }
      state.handledRemoteExchangeIds.add(pendingRemoteNegotiation.exchangeId);
    } finally {
      if (state) {
        if (state.pendingRemoteNegotiation?.exchangeId === pendingRemoteNegotiation.exchangeId) {
          state.pendingRemoteNegotiation = void 0;
          state.pendingRemoteContentMids = void 0;
        }
        state.isApplyingRemoteNegotiation = false;
        if (!state.pendingLocalExchangeId && !state.pendingRemoteNegotiation && state.queuedRemoteNegotiation) {
          state.pendingRemoteNegotiation = state.queuedRemoteNegotiation;
          state.queuedRemoteNegotiation = void 0;
        }
        if (state.pendingRemoteNegotiation) {
          void applyRemoteNegotiation();
        }
      }
    }
  }
  function sendLocalSetup(description) {
    if (!state || !description?.sdp) return;
    const setup = parseInitialSetup(description.sdp);
    const setupKey = JSON.stringify(setup);
    if (state.lastLocalSetupKey === setupKey) {
      return;
    }
    state.lastLocalSetupKey = setupKey;
    logP2p("send initial setup", {
      setup: {
        ufrag: setup.ufrag,
        fingerprintCount: setup.fingerprints.length,
        renomination: setup.renomination
      }
    });
    state.emitSignalingData(setup);
  }
  function getActiveLocalMedia() {
    return {
      hasVideo: Boolean(getStreamTrack(state?.streams.ownVideo)?.enabled),
      hasPresentation: Boolean(getStreamTrack(state?.streams.ownPresentation)?.enabled)
    };
  }
  function prepareTransceiversForRemoteOffer(contents) {
    if (!state) {
      return;
    }
    const hasRemoteAudio = contents.some((content) => content.type === "audio");
    const hasRemoteVideo = contents.filter((content) => content.type === "video").length;
    const shouldUseSharedAudioSection = hasRemoteAudio && !state.transceivers.audio.mid;
    if (shouldUseSharedAudioSection) {
      state.transceivers.audio.direction = "sendrecv";
    } else if (hasRemoteAudio && !setRemoteTransceiverDirection("remoteAudio", "audio", "recvonly")) {
      state.transceivers.remoteAudio = state.connection.addTransceiver("audio", { direction: "recvonly" });
    }
    if (hasRemoteVideo >= 1 && !setRemoteTransceiverDirection("remoteVideo", "video", "recvonly")) {
      state.transceivers.remoteVideo = state.connection.addTransceiver("video", { direction: "recvonly" });
    }
    if (hasRemoteVideo >= 2 && !setRemoteTransceiverDirection("remotePresentation", "video", "recvonly")) {
      state.transceivers.remotePresentation = state.connection.addTransceiver("video", { direction: "recvonly" });
    }
    if (!hasRemoteAudio || shouldUseSharedAudioSection) {
      setRemoteTransceiverDirection("remoteAudio", "audio", "inactive");
    }
    if (hasRemoteVideo < 1) {
      setRemoteTransceiverDirection("remoteVideo", "video", "inactive");
    }
    if (hasRemoteVideo < 2) {
      setRemoteTransceiverDirection("remotePresentation", "video", "inactive");
    }
  }
  function setRemoteTransceiverDirection(name, kind, direction) {
    if (!state?.transceivers[name]) {
      return false;
    }
    try {
      const transceiver = state.transceivers[name];
      if (transceiver.receiver.track.kind !== kind) {
        return false;
      }
      transceiver.direction = direction;
      return true;
    } catch {
      return false;
    }
  }
  function buildRemoteContentMids(contents) {
    if (!state) {
      return {};
    }
    const [audioContent, mainVideoContent, presentationContent] = orderMediaContents(contents);
    const result = {};
    if (audioContent) {
      result[audioContent.ssrc] = state.transceivers.audio.mid ? state.transceivers.remoteAudio?.mid || audioContent.ssrc : getMediaMids().audio;
    }
    if (mainVideoContent) {
      result[mainVideoContent.ssrc] = state.transceivers.remoteVideo?.mid || mainVideoContent.ssrc;
    }
    if (presentationContent) {
      result[presentationContent.ssrc] = state.transceivers.remotePresentation?.mid || presentationContent.ssrc;
    }
    return result;
  }
  function updateRemoteMediaStateFromOffer(contents) {
    if (!state) {
      return;
    }
    const remoteVideoCount = contents.filter((content) => content.type === "video").length;
    state.remoteMediaState.videoState = remoteVideoCount >= 1 ? "active" : "inactive";
    state.remoteMediaState.screencastState = remoteVideoCount >= 2 ? "active" : "inactive";
    updateStreams();
  }
  function shouldSendLocalOfferAfterRemoteAnswer() {
    if (!state || state.isOutgoing || state.pendingLocalExchangeId) {
      return false;
    }
    return Boolean(getStreamTrack(state.streams.ownAudio)?.enabled || getStreamTrack(state.streams.ownVideo)?.enabled || getStreamTrack(state.streams.ownPresentation)?.enabled);
  }
  async function bindLocalAudioToSharedRemoteOffer() {
    if (!state || state.transceivers.audio.mid) {
      return;
    }
    const audioTrack = state.senders.audio.track;
    if (!audioTrack?.enabled) {
      return;
    }
    const audioMid = getMediaMids().audio;
    const transceiver = state.connection.getTransceivers().find((item) => {
      return item.mid === audioMid && item.receiver.track.kind === "audio";
    });
    if (!transceiver || transceiver === state.transceivers.audio) {
      return;
    }
    await transceiver.sender.replaceTrack(audioTrack);
    transceiver.direction = "sendrecv";
    state.transceivers.audio = transceiver;
    state.senders.audio = transceiver.sender;
    state.transceivers.remoteAudio = void 0;
    logP2p("bound local audio to shared remote offer transceiver", {
      mid: transceiver.mid,
      track: summarizeTrack(audioTrack),
      transceivers: summarizeTransceivers()
    });
  }
  function buildRemoteSdp(setup, contents, isAnswer) {
    const mids = getMediaMids();
    const orderedContents = orderMediaContents(contents);
    const [audioContent, mainVideoContent, presentationContent] = orderedContents;
    const videoPayloadSource = mainVideoContent || presentationContent;
    const localMediaParameters = getLocalMediaParameters(mids);
    const remoteContentMids = state?.pendingRemoteContentMids || {};
    const shouldUseSharedAudioSection = !isAnswer && Boolean(audioContent) && !state?.transceivers.audio.mid;
    const remoteAudioMid = shouldUseSharedAudioSection || isAnswer ? mids.audio : audioContent ? remoteContentMids[audioContent.ssrc] : mids.audio;
    const remoteVideoMid = isAnswer ? mids.video : mainVideoContent ? remoteContentMids[mainVideoContent.ssrc] : mids.video;
    const remotePresentationMid = isAnswer ? mids.presentation : presentationContent ? remoteContentMids[presentationContent.ssrc] : mids.presentation;
    const localOfferSdp = state?.connection.localDescription?.type === "offer" ? state.connection.localDescription.sdp : void 0;
    const sharedAudioDirection = shouldUseSharedAudioSection ? "sendrecv" : void 0;
    const entries = isAnswer ? buildAnswerSsrcs(contents, mids) : [
      {
        ...buildSsrc(audioContent, remoteAudioMid, false),
        direction: sharedAudioDirection
      },
      buildSsrc(mainVideoContent, remoteVideoMid, true),
      buildSsrc(presentationContent, remotePresentationMid, true, true)
    ];
    if (!isAnswer && shouldAddLocalAudioOfferSection(entries, mids)) {
      entries.push({
        ...buildSsrc(void 0, mids.audio, false),
        isLocalOnly: true,
        isRemoved: false
      });
    }
    return buildP2pSdp({
      setup,
      mids,
      isAnswer,
      entries,
      audioPayloadTypes: audioContent?.payloadTypes?.map(p2pPayloadTypeToConference) || localMediaParameters.audioPayloadTypes,
      audioExtensions: audioContent?.rtpExtensions || localMediaParameters.audioExtensions,
      videoPayloadTypes: filterRemoteVideoPayloadTypes(videoPayloadSource)?.map(p2pPayloadTypeToConference) || localMediaParameters.videoPayloadTypes,
      videoExtensions: videoPayloadSource?.rtpExtensions || localMediaParameters.videoExtensions,
      sectionOrder: isAnswer ? getLocalOfferSections() : getEstablishedSections(),
      bundleMids: isAnswer && localOfferSdp ? parseBundleMids(localOfferSdp) : void 0
    });
  }
  function getLocalOfferSections() {
    if (!state?.connection.localDescription?.sdp || state.connection.localDescription.type !== "offer") {
      return void 0;
    }
    return parseSdpSections(state.connection.localDescription.sdp).filter((section) => section.kind !== "session");
  }
  function getEstablishedSections() {
    const sdp = state?.connection.remoteDescription?.sdp || state?.connection.localDescription?.sdp;
    if (!sdp) {
      return void 0;
    }
    return parseSdpSections(sdp).filter((section) => section.kind !== "session");
  }
  function validateRemoteAnswerSdp(offerSdp, answerSdp) {
    if (!offerSdp) {
      return;
    }
    const offerBundleMids = new Set(parseBundleMids(offerSdp) || []);
    const answerBundleMids = new Set(parseBundleMids(answerSdp) || []);
    const offerSections = parseSdpSections(offerSdp).filter((section) => section.kind !== "session");
    const answerSections = parseSdpSections(answerSdp).filter((section) => section.kind !== "session");
    const mLines = offerSections.map((offerSection, index) => {
      const answerSection = answerSections[index];
      return {
        index,
        offer: summarizeValidationMLine(offerSection, offerBundleMids),
        answer: answerSection ? summarizeValidationMLine(answerSection, answerBundleMids) : void 0
      };
    });
    const issues = mLines.flatMap(({ answer, index, offer }) => {
      if (!answer) {
        return [`m-line ${index} is missing in answer`];
      }
      const result = [];
      if (answer.mid !== offer.mid) {
        result.push(`m-line ${index} mid mismatch`);
      }
      if (answer.port !== 0 && !answer.isBundled) {
        result.push(`m-line ${index} is active but not bundled`);
      }
      if (offer.port === 0 && !offer.hasBundleOnly && answer.port !== 0) {
        result.push(`m-line ${index} answer activates rejected offer section`);
      }
      if (answer.port !== 0 && answer.hasBundleOnly) {
        result.push(`m-line ${index} active answer m-line has bundle-only`);
      }
      if (answer.port !== 0 && (answer.kind === "audio" || answer.kind === "video") && !answer.hasRtcpMux) {
        result.push(`m-line ${index} is active RTP without rtcp-mux`);
      }
      if (answer.port !== 0 && answer.kind === "video" && answer.direction !== "recvonly" && answer.direction !== "sendrecv") {
        result.push(`m-line ${index} active video direction is ${answer.direction || "missing"}`);
      }
      if (answer.port !== 0 && offer.port !== 0 && !offer.isBundled) {
        result.push(`m-line ${index} answers an unbundled offer section`);
      }
      return result;
    });
    const data = {
      mLines,
      issues
    };
    if (issues.length) {
      logP2pWarning("remote answer SDP validation failed", data);
    } else {
      logP2p("remote answer SDP validation passed", data);
    }
  }
  function summarizeValidationMLine(section, bundleMids) {
    return {
      kind: section.kind,
      mid: section.mid,
      port: getSdpPort(section),
      direction: getSdpDirection(section),
      hasRtcpMux: section.lines.includes("a=rtcp-mux"),
      hasBundleOnly: section.lines.includes("a=bundle-only"),
      isBundled: Boolean(section.mid && bundleMids.has(section.mid))
    };
  }
  function getAnswerSetupRole(mid, fallback) {
    const offerSetup = getLocalOfferSections()?.find((section) => section.mid === mid)?.lines.find((line) => line.startsWith("a=setup:"))?.slice("a=setup:".length);
    if (offerSetup === "active") {
      return "passive";
    }
    if (offerSetup === "passive") {
      return "active";
    }
    if (fallback === "active" || fallback === "passive") {
      return fallback;
    }
    return "passive";
  }
  function getLocalMediaParameters(mids) {
    const sections = state?.connection.localDescription?.sdp ? parseSdpSections(state.connection.localDescription.sdp) : [];
    const audioSection = sections.find((section) => section.mid === mids.audio);
    const videoSection = sections.find((section) => section.mid === mids.video) || sections.find((section) => section.mid === mids.presentation);
    return {
      audioPayloadTypes: audioSection?.kind === "audio" ? parsePayloadTypes(audioSection).map(p2pPayloadTypeToConference) : getDefaultAudioPayloadTypes(),
      audioExtensions: audioSection?.kind === "audio" ? parseExtmaps(audioSection) : [],
      videoPayloadTypes: videoSection?.kind === "video" ? parsePayloadTypes(videoSection).map(p2pPayloadTypeToConference) : getDefaultVideoPayloadTypes(),
      videoExtensions: videoSection?.kind === "video" ? parseExtmaps(videoSection) : []
    };
  }
  function getDefaultAudioPayloadTypes() {
    return [{
      id: 111,
      name: "opus",
      clockrate: 48e3,
      channels: 2,
      parameters: {
        minptime: 10,
        useinbandfec: 1
      }
    }];
  }
  function getDefaultVideoPayloadTypes() {
    return [{
      id: 96,
      name: "VP8",
      clockrate: 9e4,
      channels: 0
    }];
  }
  function orderMediaContents(contents) {
    const audioContent = contents.find((content) => content.type === "audio");
    const videoContents = contents.filter((content) => content.type === "video");
    return [audioContent, videoContents[0], videoContents[1]];
  }
  function shouldAddLocalAudioOfferSection(entries, mids) {
    const audioTrack = state?.transceivers.audio.sender.track;
    const sections = getEstablishedSections() || [];
    return Boolean(audioTrack?.enabled) && !entries.some((entry) => entry.mid === mids.audio && !entry.isRemoved) && !sections.some((section) => section.mid === mids.audio);
  }
  function filterRemoteVideoPayloadTypes(content) {
    const payloadTypes = content?.payloadTypes;
    if (!payloadTypes?.length) {
      return void 0;
    }
    const supportedCodecs = RTCRtpReceiver.getCapabilities("video")?.codecs || [];
    const supportedNames = new Set(supportedCodecs.map((codec) => {
      return codec.mimeType.split("/")[1]?.toUpperCase();
    }).filter(Boolean));
    const preferredCodec = payloadTypes.find((payloadType) => {
      return payloadType.name.toUpperCase() === "VP8" && supportedNames.has("VP8");
    }) || payloadTypes.find((payloadType) => {
      return payloadType.name.toUpperCase() !== "RTX" && supportedNames.has(payloadType.name.toUpperCase());
    });
    if (!preferredCodec) {
      return void 0;
    }
    const result = [preferredCodec];
    const rtxPayload = payloadTypes.find((payloadType) => {
      return payloadType.name.toUpperCase() === "RTX" && Number(payloadType.parameters?.apt) === preferredCodec.id;
    });
    if (rtxPayload) {
      result.push(rtxPayload);
    }
    return result;
  }
  function buildAnswerSsrcs(contents, mids) {
    let videoIndex = 0;
    return contents.map((content) => {
      const mid = state?.pendingLocalContentMids?.[content.ssrc] || (content.type === "audio" ? mids.audio : videoIndex++ ? mids.presentation : mids.video);
      return buildSsrc(content, mid, content.type === "video", mid === mids.presentation);
    });
  }
  function buildSsrc(content, mid, isVideo, isPresentation = false) {
    if (!content) {
      return {
        isVideo,
        isPresentation,
        isMain: false,
        isRemoved: true,
        userId: "0",
        endpoint: mid,
        mid,
        sourceGroups: []
      };
    }
    const ssrcGroups = content.ssrcGroups || [];
    const sourceGroups = ssrcGroups.length ? ssrcGroups.map((group) => {
      return {
        semantics: group.semantics,
        sources: group.ssrcs
      };
    }) : [{
      sources: [Number(content.ssrc)]
    }];
    return {
      isVideo,
      isPresentation,
      isMain: false,
      userId: "0",
      endpoint: mid,
      mid,
      sourceGroups
    };
  }
  function hasBundleOnly(section) {
    return section.lines.includes("a=bundle-only");
  }
  function isRejectedOfferSection(section) {
    return getSdpPort(section) === 0 && !hasBundleOnly(section);
  }
  function isOfferedInBundle(section, bundleMids) {
    return Boolean(section.mid && (!bundleMids || bundleMids.includes(section.mid)));
  }
  function canAcceptOfferedBundledSection(section, bundleMids) {
    return isOfferedInBundle(section, bundleMids) && !isRejectedOfferSection(section);
  }
  function buildP2pSdp({
    setup,
    mids,
    isAnswer,
    entries,
    audioPayloadTypes,
    audioExtensions,
    videoPayloadTypes,
    videoExtensions,
    sectionOrder,
    bundleMids
  }) {
    const lines = [];
    const add = (line) => {
      lines.push(line);
    };
    const addTransport = (mid) => {
      add(`a=ice-ufrag:${setup.ufrag}`);
      add(`a=ice-pwd:${setup.pwd}`);
      setup.fingerprints.forEach((fingerprint) => {
        add(`a=fingerprint:${fingerprint.hash} ${fingerprint.fingerprint}`);
        const setupRole = isAnswer ? getAnswerSetupRole(mid, fingerprint.setup) : fingerprint.setup;
        add(`a=setup:${setupRole}`);
      });
    };
    const addPayloadType = (payloadType) => {
      const channels = payloadType.channels ? `/${payloadType.channels}` : "";
      add(`a=rtpmap:${payloadType.id} ${payloadType.name}/${payloadType.clockrate}${channels}`);
      if (payloadType.parameters) {
        const parameters = Object.keys(payloadType.parameters).map((key) => {
          return `${key}=${payloadType.parameters[key]}`;
        }).join(";");
        add(`a=fmtp:${payloadType.id} ${parameters}`);
      }
      payloadType["rtcp-fbs"]?.forEach((feedback) => {
        add(`a=rtcp-fb:${payloadType.id} ${feedback.type}${feedback.subtype ? ` ${feedback.subtype}` : ""}`);
      });
    };
    const addMedia = (entry, payloadTypes, extensions, mediaType, shouldRejectRemoved = true, direction) => {
      mediaType = mediaType || (entry.isVideo ? "video" : "audio");
      const port = entry.isRemoved && shouldRejectRemoved ? 0 : 9;
      add(`m=${mediaType} ${port} UDP/TLS/RTP/SAVPF ${payloadTypes.map((payloadType) => payloadType.id).join(" ")}`);
      add("c=IN IP4 0.0.0.0");
      add(`a=mid:${entry.mid}`);
      if (port === 0) {
        add("a=inactive");
        return;
      }
      add("b=AS:1300");
      add("a=rtcp-mux");
      payloadTypes.forEach(addPayloadType);
      add("a=rtcp:1 IN IP4 0.0.0.0");
      if (entry.isVideo) {
        add("a=rtcp-rsize");
      }
      extensions.forEach(({ id, uri }) => {
        add(`a=extmap:${id} ${uri}`);
      });
      addTransport(entry.mid);
      if (entry.isRemoved) {
        add("a=inactive");
        return;
      }
      add(`a=${direction || entry.direction || (isAnswer ? "recvonly" : "sendonly")}`);
      if (isAnswer || direction === "recvonly") {
        return;
      }
      entry.sourceGroups.forEach((sourceGroup) => {
        if (sourceGroup.semantics) {
          add(`a=ssrc-group:${sourceGroup.semantics} ${sourceGroup.sources.join(" ")}`);
        }
        sourceGroup.sources.forEach((ssrc) => {
          add(`a=ssrc:${ssrc} cname:${entry.endpoint}`);
          add(`a=ssrc:${ssrc} msid:${entry.endpoint} ${entry.endpoint}`);
          add(`a=ssrc:${ssrc} mslabel:${entry.endpoint}`);
          add(`a=ssrc:${ssrc} label:${entry.endpoint}`);
        });
      });
    };
    const addApplication = (mid, shouldReject = false) => {
      add(`m=application ${shouldReject ? 0 : 1} UDP/DTLS/SCTP webrtc-datachannel`);
      add("c=IN IP4 0.0.0.0");
      add(`a=mid:${mid}`);
      if (shouldReject) {
        add("a=inactive");
        return;
      }
      addTransport(mid);
      add("a=ice-options:trickle");
      add("a=sctp-port:5000");
      add("a=max-message-size:262144");
    };
    const getOrderedMedia = (section) => {
      const entry = entries.find((item) => item.mid === section.mid) || buildSsrc(
        void 0,
        section.mid || "",
        section.kind === "video"
      );
      const shouldKeepLocalSection = !isAnswer && entry.isRemoved && shouldKeepEstablishedLocalSection(section);
      const shouldKeepRemoteSection = isAnswer && entry.isRemoved && shouldKeepRemoteReceiveSection(section);
      const keptMediaEntry = shouldKeepLocalSection || shouldKeepRemoteSection ? { ...entry, isRemoved: false } : entry;
      const shouldRejectOfferSection = isAnswer && !canAcceptOfferedBundledSection(section, bundleMids);
      const mediaEntry = shouldRejectOfferSection ? { ...keptMediaEntry, isRemoved: true } : keptMediaEntry;
      const shouldRejectRemoved = isAnswer && (mediaEntry.isRemoved || shouldRejectOfferSection);
      const payloadTypes = section.kind === "audio" ? audioPayloadTypes : videoPayloadTypes;
      const extensions = section.kind === "audio" ? audioExtensions : videoExtensions;
      const direction = shouldKeepRemoteSection ? "sendonly" : mediaEntry.isLocalOnly || shouldKeepLocalSection ? "recvonly" : void 0;
      return {
        direction,
        extensions,
        mediaEntry,
        payloadTypes,
        shouldRejectRemoved
      };
    };
    const getBundledOrderedMid = (section) => {
      const mid = section.mid || (section.kind === "application" ? mids.data : void 0);
      if (!mid) {
        return void 0;
      }
      if (section.kind === "application") {
        if (!isAnswer) {
          return mid;
        }
        return canAcceptOfferedBundledSection(section, bundleMids) ? mid : void 0;
      }
      const { mediaEntry, shouldRejectRemoved } = getOrderedMedia(section);
      return mediaEntry.isRemoved && shouldRejectRemoved ? void 0 : mediaEntry.mid;
    };
    const addOrderedSection = (section) => {
      if (section.kind === "application") {
        const mid = section.mid || mids.data;
        const shouldRejectApplication = isAnswer && !canAcceptOfferedBundledSection(section, bundleMids);
        addApplication(mid, shouldRejectApplication);
        return;
      }
      const {
        direction,
        extensions,
        mediaEntry,
        payloadTypes,
        shouldRejectRemoved
      } = getOrderedMedia(section);
      addMedia(mediaEntry, payloadTypes, extensions, section.kind, shouldRejectRemoved, direction);
    };
    const rawBundledMids = (sectionOrder?.map(getBundledOrderedMid).filter(Boolean) || [
      ...entries.filter((entry) => !entry.isRemoved).map((entry) => entry.mid),
      mids.data
    ]).concat(isAnswer ? [] : entries.filter((entry) => {
      return !entry.isRemoved && !sectionOrder?.some((section) => section.mid === entry.mid);
    }).map((entry) => entry.mid));
    const seenBundledMids = /* @__PURE__ */ new Set();
    const bundledMids = rawBundledMids.filter((mid) => {
      if (seenBundledMids.has(mid)) return false;
      seenBundledMids.add(mid);
      return true;
    });
    logP2p("generated P2P SDP bundle mids", {
      isAnswer,
      bundledMids
    });
    add("v=0");
    add(`o=- ${Date.now()} 2 IN IP4 0.0.0.0`);
    add("s=-");
    add("t=0 0");
    add("a=ice-options:trickle");
    add("a=msid-semantic:WMS *");
    add(`a=group:BUNDLE ${bundledMids.join(" ")}`);
    if (sectionOrder?.length) {
      sectionOrder.forEach(addOrderedSection);
      entries.filter((entry) => {
        return !sectionOrder.some((section) => section.mid === entry.mid);
      }).forEach((entry) => {
        const payloadTypes = entry.isVideo ? videoPayloadTypes : audioPayloadTypes;
        const extensions = entry.isVideo ? videoExtensions : audioExtensions;
        addMedia(entry, payloadTypes, extensions, void 0, true, entry.isLocalOnly ? "recvonly" : void 0);
      });
    } else {
      entries.forEach((entry) => {
        const payloadTypes = entry.isVideo ? videoPayloadTypes : audioPayloadTypes;
        const extensions = entry.isVideo ? videoExtensions : audioExtensions;
        addMedia(entry, payloadTypes, extensions, void 0, true, entry.isLocalOnly ? "recvonly" : void 0);
      });
      addApplication(mids.data);
    }
    return `${lines.join("\r\n")}\r
`;
  }
  function parseInitialSetup(sdp) {
    const sections = parseSdpSections(sdp);
    const ufrag = findSdpLineValue(sections, "a=ice-ufrag:");
    const pwd = findSdpLineValue(sections, "a=ice-pwd:");
    const fingerprints = parseFingerprints(sections);
    const iceOptions = findSdpLineValue(sections, "a=ice-options:");
    if (!ufrag || !pwd || !fingerprints.length) {
      throw Error("Failed parsing SDP transport setup");
    }
    return {
      "@type": "InitialSetup",
      ufrag,
      pwd,
      renomination: Boolean(iceOptions?.split(" ").includes("renomination")),
      fingerprints
    };
  }
  function parseMediaContents(sdp, mids, activeMedia) {
    const sections = parseSdpSections(sdp);
    const contents = [];
    const audioSection = sections.find((section) => section.mid === mids.audio);
    const videoSection = sections.find((section) => section.mid === mids.video);
    const presentationSection = sections.find((section) => section.mid === mids.presentation);
    if (audioSection) {
      contents.push(parseMediaContent(audioSection, "audio"));
    }
    if (videoSection && activeMedia?.hasVideo !== false) {
      contents.push(parseMediaContent(videoSection, "video"));
    }
    if (presentationSection && activeMedia?.hasPresentation !== false) {
      contents.push(parseMediaContent(presentationSection, "video"));
    }
    return contents;
  }
  function parseMediaContentMids(sdp, contents) {
    const sections = parseSdpSections(sdp);
    const midsBySsrc = {};
    contents.forEach((content) => {
      const section = sections.find((item) => {
        return item.mid && parseSsrcs(item).includes(Number(content.ssrc));
      });
      if (section?.mid) {
        midsBySsrc[content.ssrc] = section.mid;
      }
    });
    return midsBySsrc;
  }
  function parseAnswerContents(sdp, offeredContents, mids) {
    const sections = parseSdpSections(sdp);
    const audioSection = sections.find((section) => section.mid === mids.audio);
    const videoSections = [
      sections.find((section) => section.mid === mids.video),
      sections.find((section) => section.mid === mids.presentation)
    ].filter(Boolean);
    let videoIndex = 0;
    return offeredContents.map((content) => {
      const remoteMid = state?.pendingRemoteContentMids?.[content.ssrc];
      const section = remoteMid ? sections.find((item) => item.mid === remoteMid) : content.type === "audio" ? audioSection : videoSections[videoIndex++];
      if (!section || getSdpPort(section) === 0) {
        return void 0;
      }
      const direction = getSdpDirection(section);
      if (direction !== "recvonly" && direction !== "sendrecv") {
        return void 0;
      }
      const acceptedContent = parseMediaContent(section, content.type, content);
      if (!acceptedContent.payloadTypes?.length) {
        return void 0;
      }
      return acceptedContent;
    }).filter(Boolean);
  }
  function shouldKeepEstablishedLocalSection(section) {
    if (section.kind !== "audio" && section.kind !== "video") {
      return false;
    }
    const direction = getSdpDirection(section);
    return getSdpPort(section) !== 0 && (direction === "recvonly" || direction === "sendrecv");
  }
  function shouldKeepRemoteReceiveSection(section) {
    if (!state || getSdpDirection(section) !== "recvonly") {
      return false;
    }
    const mid = section.mid;
    if (section.kind === "audio") {
      return mid === state.transceivers.remoteAudio?.mid && hasLiveTrack(state.streams.audio);
    }
    if (section.kind === "video") {
      return mid === state.transceivers.remoteVideo?.mid && hasLiveTrack(state.streams.video) || mid === state.transceivers.remotePresentation?.mid && hasLiveTrack(state.streams.presentation);
    }
    return false;
  }
  function parseMediaContent(section, type, fallbackContent) {
    const ssrcGroups = parseSsrcGroups(section);
    const ssrc = ssrcGroups[0]?.ssrcs[0] || parseSsrcs(section)[0] || Number(fallbackContent?.ssrc);
    if (!ssrc) {
      throw Error("Failed parsing SDP media SSRC");
    }
    return {
      type,
      ssrc: fallbackContent?.ssrc || String(ssrc),
      ssrcGroups: fallbackContent ? fallbackContent.ssrcGroups || [] : ssrcGroups,
      payloadTypes: parsePayloadTypes(section),
      rtpExtensions: parseExtmaps(section)
    };
  }
  function summarizeTrack(track) {
    if (!track) {
      return void 0;
    }
    return {
      id: track.id,
      kind: track.kind,
      enabled: track.enabled,
      muted: track.muted,
      readyState: track.readyState,
      label: track.label
    };
  }
  function summarizeTransceivers() {
    if (!state) {
      return [];
    }
    return [
      { name: "audio", transceiver: state.transceivers.audio },
      { name: "remoteAudio", transceiver: state.transceivers.remoteAudio },
      { name: "video", transceiver: state.transceivers.video },
      { name: "remoteVideo", transceiver: state.transceivers.remoteVideo },
      { name: "presentation", transceiver: state.transceivers.presentation },
      { name: "remotePresentation", transceiver: state.transceivers.remotePresentation }
    ].map(({ name, transceiver }) => {
      if (!transceiver) {
        return {
          name
        };
      }
      return {
        name,
        mid: transceiver.mid,
        direction: transceiver.direction,
        currentDirection: transceiver.currentDirection,
        senderTrack: summarizeTrack(transceiver.sender.track || void 0),
        receiverTrack: summarizeTrack(transceiver.receiver.track || void 0)
      };
    });
  }
  function summarizeContents(contents) {
    return contents.map((content, index) => {
      return {
        index,
        type: content.type,
        ssrc: content.ssrc,
        ssrcGroups: content.ssrcGroups?.map((group) => {
          return {
            semantics: group.semantics,
            count: group.ssrcs.length
          };
        }) || [],
        payloads: content.payloadTypes?.map((payload) => {
          return `${payload.id}:${payload.name}`;
        }) || [],
        extensions: content.rtpExtensions?.map((extension) => {
          return `${extension.id}:${extension.uri}`;
        }) || []
      };
    });
  }
  async function processSignalingMessage(message) {
    if (!state || !message) return;
    switch (message["@type"]) {
      case "MediaState": {
        const videoState = message.videoState === "inactive" && hasLiveTrack(state.streams.video) ? "active" : message.videoState;
        const screencastState = message.screencastState === "inactive" && hasLiveTrack(state.streams.presentation) ? "active" : message.screencastState;
        state.remoteMediaState = {
          isMuted: message.muted,
          isBatteryLow: message.lowBattery,
          videoState,
          videoRotation: message.videoRotation,
          screencastState
        };
        updateStreams();
        break;
      }
      case "Candidates": {
        logP2p("received ICE candidates", {
          exchangeId: message.exchangeId,
          ufrag: message.ufrag,
          pendingRemoteExchangeId: state.pendingRemoteNegotiation?.exchangeId,
          remoteDescriptionMids: getRemoteDescriptionMids(state.connection),
          count: message.candidates.length
        });
        state.pendingCandidates.push(...message.candidates.map((candidate) => {
          return {
            ...candidate,
            exchangeId: message.exchangeId,
            ufrag: message.ufrag || candidate.usernameFragment
          };
        }));
        await commitPendingIceCandidates();
        break;
      }
      case "InitialSetup": {
        state.remoteSetup = message;
        await applyRemoteNegotiation();
        break;
      }
      case "NegotiateChannels": {
        if (state.handledRemoteExchangeIds.has(message.exchangeId)) {
          logP2p("ignore duplicate remote negotiation", {
            exchangeId: message.exchangeId
          });
          return;
        }
        if (state.isApplyingRemoteNegotiation && state.pendingRemoteNegotiation?.exchangeId === message.exchangeId) {
          logP2p("ignore in-flight duplicate remote negotiation", {
            exchangeId: message.exchangeId
          });
          return;
        }
        if (state.pendingLocalExchangeId && message.exchangeId !== state.pendingLocalExchangeId) {
          if (state.isOutgoing) {
            state.queuedRemoteNegotiation = message;
            logP2p("queue remote offer until local answer is applied", {
              exchangeId: message.exchangeId,
              pendingLocalExchangeId: state.pendingLocalExchangeId
            });
            return;
          }
          state.pendingLocalExchangeId = void 0;
        }
        state.pendingRemoteNegotiation = message;
        await applyRemoteNegotiation();
        break;
      }
    }
  }
  async function commitPendingIceCandidates() {
    if (!state || !state.pendingCandidates.length) {
      return;
    }
    const { connection, pendingCandidates } = state;
    const candidatesToAdd = [];
    const queuedCandidates = [];
    pendingCandidates.forEach((candidate) => {
      const decision = getCandidateCommitDecision(candidate);
      logP2p("ICE candidate routing", {
        decision,
        exchangeId: candidate.exchangeId,
        ufrag: getCandidateUfrag(candidate),
        pendingRemoteExchangeId: state?.pendingRemoteNegotiation?.exchangeId,
        appliedRemoteExchangeId: state?.appliedRemoteExchangeId,
        remoteDescriptionMids: getRemoteDescriptionMids(connection)
      });
      if (decision === "add") {
        candidatesToAdd.push(candidate);
      } else if (decision === "queue") {
        queuedCandidates.push(candidate);
      }
    });
    state.pendingCandidates = queuedCandidates;
    await Promise.all(candidatesToAdd.map((candidate) => {
      return tryAddCandidate(connection, candidate);
    }));
  }
  function getCandidateCommitDecision(candidate) {
    if (!state?.connection.remoteDescription) {
      return "queue";
    }
    const candidateExchangeId = candidate.exchangeId;
    const candidateUfrag = getCandidateUfrag(candidate);
    const remoteUfrags = getRemoteDescriptionUfrags(state.connection);
    const isCurrentUfrag = !candidateUfrag || remoteUfrags.has(candidateUfrag) || candidateUfrag === state.appliedRemoteUfrag;
    if (candidateExchangeId) {
      if (state.appliedRemoteExchangeIds.has(candidateExchangeId)) {
        return isCurrentUfrag ? "add" : "drop";
      }
      if (candidateExchangeId === state.pendingLocalExchangeId || candidateExchangeId === state.pendingRemoteNegotiation?.exchangeId || candidateExchangeId === state.queuedRemoteNegotiation?.exchangeId) {
        return "queue";
      }
      if (state.handledRemoteExchangeIds.has(candidateExchangeId)) {
        return "drop";
      }
      return "queue";
    }
    if (isCurrentUfrag) {
      return "add";
    }
    return "queue";
  }
  async function tryAddCandidate(connection, candidate) {
    const sdpString = normalizeCandidateComponent(candidate.sdpString);
    if (!sdpString) {
      return;
    }
    const rtcCandidate = {
      candidate: sdpString,
      sdpMid: candidate.sdpMid,
      sdpMLineIndex: candidate.sdpMLineIndex,
      usernameFragment: getCandidateUfrag(candidate)
    };
    if (!rtcCandidate.sdpMid && (rtcCandidate.sdpMLineIndex === void 0 || rtcCandidate.sdpMLineIndex === null)) {
      const bundleMid = getRemoteBundleMid(connection);
      if (bundleMid === void 0) {
        logP2p("drop ICE candidate without media id", {
          candidate: rtcCandidate,
          remoteSdpSummary: getRemoteSdpSummary(connection)
        });
        return;
      }
      rtcCandidate.sdpMid = bundleMid;
    }
    await addIceCandidate(connection, rtcCandidate);
  }
  async function addIceCandidate(connection, candidate) {
    try {
      await connection.addIceCandidate(candidate);
    } catch (error) {
      logP2pWarning("failed to add ICE candidate", {
        candidate,
        remoteSdpSummary: getRemoteSdpSummary(connection),
        errorName: error instanceof Error ? error.name : void 0,
        errorMessage: error instanceof Error ? error.message : String(error)
      });
    }
  }
  function getRemoteBundleMid(connection) {
    const sdp = connection.remoteDescription?.sdp;
    return sdp ? parseBundleMids(sdp)?.[0] : void 0;
  }
  function getCandidateUfrag(candidate) {
    return candidate.ufrag || candidate.usernameFragment || void 0;
  }
  function getRemoteDescriptionUfrags(connection) {
    const sdp = connection.remoteDescription?.sdp;
    if (!sdp) {
      return /* @__PURE__ */ new Set();
    }
    const sections = parseSdpSections(sdp);
    const ufrags = /* @__PURE__ */ new Set();
    sections.forEach((section) => {
      const ufrag = findSdpLineValue(sections, "a=ice-ufrag:", section);
      if (ufrag) {
        ufrags.add(ufrag);
      }
    });
    return ufrags;
  }
  function getRemoteDescriptionMids(connection) {
    const sdp = connection.remoteDescription?.sdp;
    if (!sdp) {
      return [];
    }
    const sections = parseSdpSections(sdp);
    return sections.filter((section) => {
      return section.kind !== "session";
    }).map((section, index) => {
      return {
        index,
        kind: section.kind,
        mid: section.mid,
        port: getSdpPort(section),
        ufrag: findSdpLineValue(sections, "a=ice-ufrag:", section)
      };
    });
  }
  function getRemoteSdpSummary(connection) {
    const sdp = connection.remoteDescription?.sdp;
    return sdp ? summarizeSdp(sdp) : void 0;
  }
  function normalizeCandidateComponent(sdpString) {
    if (!sdpString) {
      return void 0;
    }
    const component = sdpString.match(/^candidate:\S+ (\d+) /)?.[1];
    if (component === "2") {
      return void 0;
    }
    return sdpString;
  }

  // node_modules/fflate/esm/browser.js
  var u8 = Uint8Array;
  var u16 = Uint16Array;
  var i32 = Int32Array;
  var fleb = new u8([
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    1,
    1,
    1,
    2,
    2,
    2,
    2,
    3,
    3,
    3,
    3,
    4,
    4,
    4,
    4,
    5,
    5,
    5,
    5,
    0,
    /* unused */
    0,
    0,
    /* impossible */
    0
  ]);
  var fdeb = new u8([
    0,
    0,
    0,
    0,
    1,
    1,
    2,
    2,
    3,
    3,
    4,
    4,
    5,
    5,
    6,
    6,
    7,
    7,
    8,
    8,
    9,
    9,
    10,
    10,
    11,
    11,
    12,
    12,
    13,
    13,
    /* unused */
    0,
    0
  ]);
  var clim = new u8([16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]);
  var freb = function(eb, start2) {
    var b = new u16(31);
    for (var i = 0; i < 31; ++i) {
      b[i] = start2 += 1 << eb[i - 1];
    }
    var r = new i32(b[30]);
    for (var i = 1; i < 30; ++i) {
      for (var j = b[i]; j < b[i + 1]; ++j) {
        r[j] = j - b[i] << 5 | i;
      }
    }
    return { b, r };
  };
  var _a = freb(fleb, 2);
  var fl = _a.b;
  var revfl = _a.r;
  fl[28] = 258, revfl[258] = 28;
  var _b = freb(fdeb, 0);
  var fd = _b.b;
  var revfd = _b.r;
  var rev = new u16(32768);
  for (i = 0; i < 32768; ++i) {
    x = (i & 43690) >> 1 | (i & 21845) << 1;
    x = (x & 52428) >> 2 | (x & 13107) << 2;
    x = (x & 61680) >> 4 | (x & 3855) << 4;
    rev[i] = ((x & 65280) >> 8 | (x & 255) << 8) >> 1;
  }
  var x;
  var i;
  var hMap = (function(cd, mb, r) {
    var s = cd.length;
    var i = 0;
    var l = new u16(mb);
    for (; i < s; ++i) {
      if (cd[i])
        ++l[cd[i] - 1];
    }
    var le = new u16(mb);
    for (i = 1; i < mb; ++i) {
      le[i] = le[i - 1] + l[i - 1] << 1;
    }
    var co;
    if (r) {
      co = new u16(1 << mb);
      var rvb = 15 - mb;
      for (i = 0; i < s; ++i) {
        if (cd[i]) {
          var sv = i << 4 | cd[i];
          var r_1 = mb - cd[i];
          var v = le[cd[i] - 1]++ << r_1;
          for (var m = v | (1 << r_1) - 1; v <= m; ++v) {
            co[rev[v] >> rvb] = sv;
          }
        }
      }
    } else {
      co = new u16(s);
      for (i = 0; i < s; ++i) {
        if (cd[i]) {
          co[i] = rev[le[cd[i] - 1]++] >> 15 - cd[i];
        }
      }
    }
    return co;
  });
  var flt = new u8(288);
  for (i = 0; i < 144; ++i)
    flt[i] = 8;
  var i;
  for (i = 144; i < 256; ++i)
    flt[i] = 9;
  var i;
  for (i = 256; i < 280; ++i)
    flt[i] = 7;
  var i;
  for (i = 280; i < 288; ++i)
    flt[i] = 8;
  var i;
  var fdt = new u8(32);
  for (i = 0; i < 32; ++i)
    fdt[i] = 5;
  var i;
  var flm = /* @__PURE__ */ hMap(flt, 9, 0);
  var flrm = /* @__PURE__ */ hMap(flt, 9, 1);
  var fdm = /* @__PURE__ */ hMap(fdt, 5, 0);
  var fdrm = /* @__PURE__ */ hMap(fdt, 5, 1);
  var max = function(a) {
    var m = a[0];
    for (var i = 1; i < a.length; ++i) {
      if (a[i] > m)
        m = a[i];
    }
    return m;
  };
  var bits = function(d, p, m) {
    var o = p / 8 | 0;
    return (d[o] | d[o + 1] << 8) >> (p & 7) & m;
  };
  var bits16 = function(d, p) {
    var o = p / 8 | 0;
    return (d[o] | d[o + 1] << 8 | d[o + 2] << 16) >> (p & 7);
  };
  var shft = function(p) {
    return (p + 7) / 8 | 0;
  };
  var slc = function(v, s, e) {
    if (s == null || s < 0)
      s = 0;
    if (e == null || e > v.length)
      e = v.length;
    return new u8(v.subarray(s, e));
  };
  var ec = [
    "unexpected EOF",
    "invalid block type",
    "invalid length/literal",
    "invalid distance",
    "stream finished",
    "no stream handler",
    ,
    "no callback",
    "invalid UTF-8 data",
    "extra field too long",
    "date not in range 1980-2099",
    "filename too long",
    "stream finishing",
    "invalid zip data"
    // determined by unknown compression method
  ];
  var err = function(ind, msg, nt) {
    var e = new Error(msg || ec[ind]);
    e.code = ind;
    if (Error.captureStackTrace)
      Error.captureStackTrace(e, err);
    if (!nt)
      throw e;
    return e;
  };
  var inflt = function(dat, st, buf, dict) {
    var sl = dat.length, dl = dict ? dict.length : 0;
    if (!sl || st.f && !st.l)
      return buf || new u8(0);
    var noBuf = !buf;
    var resize = noBuf || st.i != 2;
    var noSt = st.i;
    if (noBuf)
      buf = new u8(sl * 3);
    var cbuf = function(l2) {
      var bl = buf.length;
      if (l2 > bl) {
        var nbuf = new u8(Math.max(bl * 2, l2));
        nbuf.set(buf);
        buf = nbuf;
      }
    };
    var final = st.f || 0, pos = st.p || 0, bt = st.b || 0, lm = st.l, dm = st.d, lbt = st.m, dbt = st.n;
    var tbts = sl * 8;
    do {
      if (!lm) {
        final = bits(dat, pos, 1);
        var type = bits(dat, pos + 1, 3);
        pos += 3;
        if (!type) {
          var s = shft(pos) + 4, l = dat[s - 4] | dat[s - 3] << 8, t = s + l;
          if (t > sl) {
            if (noSt)
              err(0);
            break;
          }
          if (resize)
            cbuf(bt + l);
          buf.set(dat.subarray(s, t), bt);
          st.b = bt += l, st.p = pos = t * 8, st.f = final;
          continue;
        } else if (type == 1)
          lm = flrm, dm = fdrm, lbt = 9, dbt = 5;
        else if (type == 2) {
          var hLit = bits(dat, pos, 31) + 257, hcLen = bits(dat, pos + 10, 15) + 4;
          var tl = hLit + bits(dat, pos + 5, 31) + 1;
          pos += 14;
          var ldt = new u8(tl);
          var clt = new u8(19);
          for (var i = 0; i < hcLen; ++i) {
            clt[clim[i]] = bits(dat, pos + i * 3, 7);
          }
          pos += hcLen * 3;
          var clb = max(clt), clbmsk = (1 << clb) - 1;
          var clm = hMap(clt, clb, 1);
          for (var i = 0; i < tl; ) {
            var r = clm[bits(dat, pos, clbmsk)];
            pos += r & 15;
            var s = r >> 4;
            if (s < 16) {
              ldt[i++] = s;
            } else {
              var c = 0, n = 0;
              if (s == 16)
                n = 3 + bits(dat, pos, 3), pos += 2, c = ldt[i - 1];
              else if (s == 17)
                n = 3 + bits(dat, pos, 7), pos += 3;
              else if (s == 18)
                n = 11 + bits(dat, pos, 127), pos += 7;
              while (n--)
                ldt[i++] = c;
            }
          }
          var lt = ldt.subarray(0, hLit), dt = ldt.subarray(hLit);
          lbt = max(lt);
          dbt = max(dt);
          lm = hMap(lt, lbt, 1);
          dm = hMap(dt, dbt, 1);
        } else
          err(1);
        if (pos > tbts) {
          if (noSt)
            err(0);
          break;
        }
      }
      if (resize)
        cbuf(bt + 131072);
      var lms = (1 << lbt) - 1, dms = (1 << dbt) - 1;
      var lpos = pos;
      for (; ; lpos = pos) {
        var c = lm[bits16(dat, pos) & lms], sym = c >> 4;
        pos += c & 15;
        if (pos > tbts) {
          if (noSt)
            err(0);
          break;
        }
        if (!c)
          err(2);
        if (sym < 256)
          buf[bt++] = sym;
        else if (sym == 256) {
          lpos = pos, lm = null;
          break;
        } else {
          var add = sym - 254;
          if (sym > 264) {
            var i = sym - 257, b = fleb[i];
            add = bits(dat, pos, (1 << b) - 1) + fl[i];
            pos += b;
          }
          var d = dm[bits16(dat, pos) & dms], dsym = d >> 4;
          if (!d)
            err(3);
          pos += d & 15;
          var dt = fd[dsym];
          if (dsym > 3) {
            var b = fdeb[dsym];
            dt += bits16(dat, pos) & (1 << b) - 1, pos += b;
          }
          if (pos > tbts) {
            if (noSt)
              err(0);
            break;
          }
          if (resize)
            cbuf(bt + 131072);
          var end = bt + add;
          if (bt < dt) {
            var shift = dl - dt, dend = Math.min(dt, end);
            if (shift + bt < 0)
              err(3);
            for (; bt < dend; ++bt)
              buf[bt] = dict[shift + bt];
          }
          for (; bt < end; ++bt)
            buf[bt] = buf[bt - dt];
        }
      }
      st.l = lm, st.p = lpos, st.b = bt, st.f = final;
      if (lm)
        final = 1, st.m = lbt, st.d = dm, st.n = dbt;
    } while (!final);
    return bt != buf.length && noBuf ? slc(buf, 0, bt) : buf.subarray(0, bt);
  };
  var wbits = function(d, p, v) {
    v <<= p & 7;
    var o = p / 8 | 0;
    d[o] |= v;
    d[o + 1] |= v >> 8;
  };
  var wbits16 = function(d, p, v) {
    v <<= p & 7;
    var o = p / 8 | 0;
    d[o] |= v;
    d[o + 1] |= v >> 8;
    d[o + 2] |= v >> 16;
  };
  var hTree = function(d, mb) {
    var t = [];
    for (var i = 0; i < d.length; ++i) {
      if (d[i])
        t.push({ s: i, f: d[i] });
    }
    var s = t.length;
    var t2 = t.slice();
    if (!s)
      return { t: et, l: 0 };
    if (s == 1) {
      var v = new u8(t[0].s + 1);
      v[t[0].s] = 1;
      return { t: v, l: 1 };
    }
    t.sort(function(a, b) {
      return a.f - b.f;
    });
    t.push({ s: -1, f: 25001 });
    var l = t[0], r = t[1], i0 = 0, i1 = 1, i2 = 2;
    t[0] = { s: -1, f: l.f + r.f, l, r };
    while (i1 != s - 1) {
      l = t[t[i0].f < t[i2].f ? i0++ : i2++];
      r = t[i0 != i1 && t[i0].f < t[i2].f ? i0++ : i2++];
      t[i1++] = { s: -1, f: l.f + r.f, l, r };
    }
    var maxSym = t2[0].s;
    for (var i = 1; i < s; ++i) {
      if (t2[i].s > maxSym)
        maxSym = t2[i].s;
    }
    var tr = new u16(maxSym + 1);
    var mbt = ln(t[i1 - 1], tr, 0);
    if (mbt > mb) {
      var i = 0, dt = 0;
      var lft = mbt - mb, cst = 1 << lft;
      t2.sort(function(a, b) {
        return tr[b.s] - tr[a.s] || a.f - b.f;
      });
      for (; i < s; ++i) {
        var i2_1 = t2[i].s;
        if (tr[i2_1] > mb) {
          dt += cst - (1 << mbt - tr[i2_1]);
          tr[i2_1] = mb;
        } else
          break;
      }
      dt >>= lft;
      while (dt > 0) {
        var i2_2 = t2[i].s;
        if (tr[i2_2] < mb)
          dt -= 1 << mb - tr[i2_2]++ - 1;
        else
          ++i;
      }
      for (; i >= 0 && dt; --i) {
        var i2_3 = t2[i].s;
        if (tr[i2_3] == mb) {
          --tr[i2_3];
          ++dt;
        }
      }
      mbt = mb;
    }
    return { t: new u8(tr), l: mbt };
  };
  var ln = function(n, l, d) {
    return n.s == -1 ? Math.max(ln(n.l, l, d + 1), ln(n.r, l, d + 1)) : l[n.s] = d;
  };
  var lc = function(c) {
    var s = c.length;
    while (s && !c[--s])
      ;
    var cl = new u16(++s);
    var cli = 0, cln = c[0], cls = 1;
    var w = function(v) {
      cl[cli++] = v;
    };
    for (var i = 1; i <= s; ++i) {
      if (c[i] == cln && i != s)
        ++cls;
      else {
        if (!cln && cls > 2) {
          for (; cls > 138; cls -= 138)
            w(32754);
          if (cls > 2) {
            w(cls > 10 ? cls - 11 << 5 | 28690 : cls - 3 << 5 | 12305);
            cls = 0;
          }
        } else if (cls > 3) {
          w(cln), --cls;
          for (; cls > 6; cls -= 6)
            w(8304);
          if (cls > 2)
            w(cls - 3 << 5 | 8208), cls = 0;
        }
        while (cls--)
          w(cln);
        cls = 1;
        cln = c[i];
      }
    }
    return { c: cl.subarray(0, cli), n: s };
  };
  var clen = function(cf, cl) {
    var l = 0;
    for (var i = 0; i < cl.length; ++i)
      l += cf[i] * cl[i];
    return l;
  };
  var wfblk = function(out, pos, dat) {
    var s = dat.length;
    var o = shft(pos + 2);
    out[o] = s & 255;
    out[o + 1] = s >> 8;
    out[o + 2] = out[o] ^ 255;
    out[o + 3] = out[o + 1] ^ 255;
    for (var i = 0; i < s; ++i)
      out[o + i + 4] = dat[i];
    return (o + 4 + s) * 8;
  };
  var wblk = function(dat, out, final, syms, lf, df, eb, li, bs, bl, p) {
    wbits(out, p++, final);
    ++lf[256];
    var _a2 = hTree(lf, 15), dlt = _a2.t, mlb = _a2.l;
    var _b2 = hTree(df, 15), ddt = _b2.t, mdb = _b2.l;
    var _c = lc(dlt), lclt = _c.c, nlc = _c.n;
    var _d = lc(ddt), lcdt = _d.c, ndc = _d.n;
    var lcfreq = new u16(19);
    for (var i = 0; i < lclt.length; ++i)
      ++lcfreq[lclt[i] & 31];
    for (var i = 0; i < lcdt.length; ++i)
      ++lcfreq[lcdt[i] & 31];
    var _e = hTree(lcfreq, 7), lct = _e.t, mlcb = _e.l;
    var nlcc = 19;
    for (; nlcc > 4 && !lct[clim[nlcc - 1]]; --nlcc)
      ;
    var flen = bl + 5 << 3;
    var ftlen = clen(lf, flt) + clen(df, fdt) + eb;
    var dtlen = clen(lf, dlt) + clen(df, ddt) + eb + 14 + 3 * nlcc + clen(lcfreq, lct) + 2 * lcfreq[16] + 3 * lcfreq[17] + 7 * lcfreq[18];
    if (bs >= 0 && flen <= ftlen && flen <= dtlen)
      return wfblk(out, p, dat.subarray(bs, bs + bl));
    var lm, ll, dm, dl;
    wbits(out, p, 1 + (dtlen < ftlen)), p += 2;
    if (dtlen < ftlen) {
      lm = hMap(dlt, mlb, 0), ll = dlt, dm = hMap(ddt, mdb, 0), dl = ddt;
      var llm = hMap(lct, mlcb, 0);
      wbits(out, p, nlc - 257);
      wbits(out, p + 5, ndc - 1);
      wbits(out, p + 10, nlcc - 4);
      p += 14;
      for (var i = 0; i < nlcc; ++i)
        wbits(out, p + 3 * i, lct[clim[i]]);
      p += 3 * nlcc;
      var lcts = [lclt, lcdt];
      for (var it = 0; it < 2; ++it) {
        var clct = lcts[it];
        for (var i = 0; i < clct.length; ++i) {
          var len = clct[i] & 31;
          wbits(out, p, llm[len]), p += lct[len];
          if (len > 15)
            wbits(out, p, clct[i] >> 5 & 127), p += clct[i] >> 12;
        }
      }
    } else {
      lm = flm, ll = flt, dm = fdm, dl = fdt;
    }
    for (var i = 0; i < li; ++i) {
      var sym = syms[i];
      if (sym > 255) {
        var len = sym >> 18 & 31;
        wbits16(out, p, lm[len + 257]), p += ll[len + 257];
        if (len > 7)
          wbits(out, p, sym >> 23 & 31), p += fleb[len];
        var dst = sym & 31;
        wbits16(out, p, dm[dst]), p += dl[dst];
        if (dst > 3)
          wbits16(out, p, sym >> 5 & 8191), p += fdeb[dst];
      } else {
        wbits16(out, p, lm[sym]), p += ll[sym];
      }
    }
    wbits16(out, p, lm[256]);
    return p + ll[256];
  };
  var deo = /* @__PURE__ */ new i32([65540, 131080, 131088, 131104, 262176, 1048704, 1048832, 2114560, 2117632]);
  var et = /* @__PURE__ */ new u8(0);
  var dflt = function(dat, lvl, plvl, pre, post, st) {
    var s = st.z || dat.length;
    var o = new u8(pre + s + 5 * (1 + Math.ceil(s / 7e3)) + post);
    var w = o.subarray(pre, o.length - post);
    var lst = st.l;
    var pos = (st.r || 0) & 7;
    if (lvl) {
      if (pos)
        w[0] = st.r >> 3;
      var opt = deo[lvl - 1];
      var n = opt >> 13, c = opt & 8191;
      var msk_1 = (1 << plvl) - 1;
      var prev = st.p || new u16(32768), head = st.h || new u16(msk_1 + 1);
      var bs1_1 = Math.ceil(plvl / 3), bs2_1 = 2 * bs1_1;
      var hsh = function(i2) {
        return (dat[i2] ^ dat[i2 + 1] << bs1_1 ^ dat[i2 + 2] << bs2_1) & msk_1;
      };
      var syms = new i32(25e3);
      var lf = new u16(288), df = new u16(32);
      var lc_1 = 0, eb = 0, i = st.i || 0, li = 0, wi = st.w || 0, bs = 0;
      for (; i + 2 < s; ++i) {
        var hv = hsh(i);
        var imod = i & 32767, pimod = head[hv];
        prev[imod] = pimod;
        head[hv] = imod;
        if (wi <= i) {
          var rem = s - i;
          if ((lc_1 > 7e3 || li > 24576) && (rem > 423 || !lst)) {
            pos = wblk(dat, w, 0, syms, lf, df, eb, li, bs, i - bs, pos);
            li = lc_1 = eb = 0, bs = i;
            for (var j = 0; j < 286; ++j)
              lf[j] = 0;
            for (var j = 0; j < 30; ++j)
              df[j] = 0;
          }
          var l = 2, d = 0, ch_1 = c, dif = imod - pimod & 32767;
          if (rem > 2 && hv == hsh(i - dif)) {
            var maxn = Math.min(n, rem) - 1;
            var maxd = Math.min(32767, i);
            var ml = Math.min(258, rem);
            while (dif <= maxd && --ch_1 && imod != pimod) {
              if (dat[i + l] == dat[i + l - dif]) {
                var nl = 0;
                for (; nl < ml && dat[i + nl] == dat[i + nl - dif]; ++nl)
                  ;
                if (nl > l) {
                  l = nl, d = dif;
                  if (nl > maxn)
                    break;
                  var mmd = Math.min(dif, nl - 2);
                  var md = 0;
                  for (var j = 0; j < mmd; ++j) {
                    var ti = i - dif + j & 32767;
                    var pti = prev[ti];
                    var cd = ti - pti & 32767;
                    if (cd > md)
                      md = cd, pimod = ti;
                  }
                }
              }
              imod = pimod, pimod = prev[imod];
              dif += imod - pimod & 32767;
            }
          }
          if (d) {
            syms[li++] = 268435456 | revfl[l] << 18 | revfd[d];
            var lin = revfl[l] & 31, din = revfd[d] & 31;
            eb += fleb[lin] + fdeb[din];
            ++lf[257 + lin];
            ++df[din];
            wi = i + l;
            ++lc_1;
          } else {
            syms[li++] = dat[i];
            ++lf[dat[i]];
          }
        }
      }
      for (i = Math.max(i, wi); i < s; ++i) {
        syms[li++] = dat[i];
        ++lf[dat[i]];
      }
      pos = wblk(dat, w, lst, syms, lf, df, eb, li, bs, i - bs, pos);
      if (!lst) {
        st.r = pos & 7 | w[pos / 8 | 0] << 3;
        pos -= 7;
        st.h = head, st.p = prev, st.i = i, st.w = wi;
      }
    } else {
      for (var i = st.w || 0; i < s + lst; i += 65535) {
        var e = i + 65535;
        if (e >= s) {
          w[pos / 8 | 0] = lst;
          e = s;
        }
        pos = wfblk(w, pos + 1, dat.subarray(i, e));
      }
      st.i = s;
    }
    return slc(o, 0, pre + shft(pos) + post);
  };
  var crct = /* @__PURE__ */ (function() {
    var t = new Int32Array(256);
    for (var i = 0; i < 256; ++i) {
      var c = i, k = 9;
      while (--k)
        c = (c & 1 && -306674912) ^ c >>> 1;
      t[i] = c;
    }
    return t;
  })();
  var crc = function() {
    var c = -1;
    return {
      p: function(d) {
        var cr = c;
        for (var i = 0; i < d.length; ++i)
          cr = crct[cr & 255 ^ d[i]] ^ cr >>> 8;
        c = cr;
      },
      d: function() {
        return ~c;
      }
    };
  };
  var dopt = function(dat, opt, pre, post, st) {
    if (!st) {
      st = { l: 1 };
      if (opt.dictionary) {
        var dict = opt.dictionary.subarray(-32768);
        var newDat = new u8(dict.length + dat.length);
        newDat.set(dict);
        newDat.set(dat, dict.length);
        dat = newDat;
        st.w = dict.length;
      }
    }
    return dflt(dat, opt.level == null ? 6 : opt.level, opt.mem == null ? st.l ? Math.ceil(Math.max(8, Math.min(13, Math.log(dat.length))) * 1.5) : 20 : 12 + opt.mem, pre, post, st);
  };
  var wbytes = function(d, b, v) {
    for (; v; ++b)
      d[b] = v, v >>>= 8;
  };
  var gzh = function(c, o) {
    var fn = o.filename;
    c[0] = 31, c[1] = 139, c[2] = 8, c[8] = o.level < 2 ? 4 : o.level == 9 ? 2 : 0, c[9] = 3;
    if (o.mtime != 0)
      wbytes(c, 4, Math.floor(new Date(o.mtime || Date.now()) / 1e3));
    if (fn) {
      c[3] = 8;
      for (var i = 0; i <= fn.length; ++i)
        c[i + 10] = fn.charCodeAt(i);
    }
  };
  var gzs = function(d) {
    if (d[0] != 31 || d[1] != 139 || d[2] != 8)
      err(6, "invalid gzip data");
    var flg = d[3];
    var st = 10;
    if (flg & 4)
      st += (d[10] | d[11] << 8) + 2;
    for (var zs = (flg >> 3 & 1) + (flg >> 4 & 1); zs > 0; zs -= !d[st++])
      ;
    return st + (flg & 2);
  };
  var gzl = function(d) {
    var l = d.length;
    return (d[l - 4] | d[l - 3] << 8 | d[l - 2] << 16 | d[l - 1] << 24) >>> 0;
  };
  var gzhl = function(o) {
    return 10 + (o.filename ? o.filename.length + 1 : 0);
  };
  function gzipSync(data, opts) {
    if (!opts)
      opts = {};
    var c = crc(), l = data.length;
    c.p(data);
    var d = dopt(data, opts, gzhl(opts), 8), s = d.length;
    return gzh(d, opts), wbytes(d, s - 8, c.d()), wbytes(d, s - 4, l), d;
  }
  function gunzipSync(data, opts) {
    var st = gzs(data);
    if (st + 8 > data.length)
      err(6, "invalid gzip data");
    return inflt(data.subarray(st, -8), { i: 2 }, opts && opts.out || new u8(gzl(data)), opts && opts.dictionary);
  }
  var td = typeof TextDecoder != "undefined" && /* @__PURE__ */ new TextDecoder();
  var tds = 0;
  try {
    td.decode(et, { stream: true });
    tds = 1;
  } catch (e) {
  }

  // src/util/encoding/buffer.ts
  function concat(...buffers) {
    const totalLength = buffers.reduce((acc, buffer) => acc + buffer.length, 0);
    const result = new Uint8Array(totalLength);
    let offset = 0;
    for (const buffer of buffers) {
      result.set(buffer, offset);
      offset += buffer.length;
    }
    return result;
  }
  function copy(buffer) {
    return new Uint8Array(buffer);
  }
  function buffersEqual(buffer1, buffer2) {
    if (buffer1.length !== buffer2.length) {
      return false;
    }
    for (let i = 0; i < buffer1.length; i++) {
      if (buffer1[i] !== buffer2[i]) {
        return false;
      }
    }
    return true;
  }
  function compareBuffersConstantTime(buffer1, buffer2) {
    if (buffer1.length !== buffer2.length) {
      return false;
    }
    let difference = 0;
    for (let byteIndex = 0; byteIndex < buffer1.length; byteIndex++) {
      difference |= buffer1[byteIndex] ^ buffer2[byteIndex];
    }
    return difference === 0;
  }
  function readUint32LE(buffer, offset = 0) {
    checkBounds(buffer, offset, 4);
    return (buffer[offset] | buffer[offset + 1] << 8 | buffer[offset + 2] << 16) + buffer[offset + 3] * 16777216;
  }
  function readUint32BE(buffer, offset = 0) {
    checkBounds(buffer, offset, 4);
    return buffer[offset] * 16777216 + (buffer[offset + 1] << 16 | buffer[offset + 2] << 8 | buffer[offset + 3]);
  }
  function writeUint32LE(buffer, value, offset = 0) {
    checkBounds(buffer, offset, 4);
    buffer[offset] = value & 255;
    buffer[offset + 1] = value >>> 8;
    buffer[offset + 2] = value >>> 16;
    buffer[offset + 3] = value >>> 24;
  }
  function writeUint32BE(buffer, value, offset = 0) {
    checkBounds(buffer, offset, 4);
    buffer[offset] = value >>> 24;
    buffer[offset + 1] = value >>> 16;
    buffer[offset + 2] = value >>> 8;
    buffer[offset + 3] = value & 255;
  }
  var HEX_VALUES = buildHexValues();
  var BASE64_VALUES = buildBase64Values();
  var textEncoder = new TextEncoder();
  var textDecoder = new TextDecoder();
  function bufferFromUtf8(value) {
    return textEncoder.encode(value);
  }
  function bufferToUtf8(bytes) {
    return textDecoder.decode(bytes);
  }
  function checkBounds(buffer, offset, byteLength) {
    if (!Number.isInteger(offset) || offset < 0 || offset + byteLength > buffer.length) {
      throw new RangeError("Offset is outside the bounds of the buffer");
    }
  }
  function buildHexValues() {
    const values = new Int8Array(128).fill(-1);
    for (let charCode = 48; charCode <= 57; charCode++) {
      values[charCode] = charCode - 48;
    }
    for (let i = 0; i < 6; i++) {
      values[65 + i] = i + 10;
      values[97 + i] = i + 10;
    }
    return values;
  }
  function buildBase64Values() {
    const values = new Int8Array(128).fill(-1);
    for (let charCode = 65; charCode <= 90; charCode++) {
      values[charCode] = charCode - 65;
    }
    for (let charCode = 97; charCode <= 122; charCode++) {
      values[charCode] = charCode - 97 + 26;
    }
    for (let charCode = 48; charCode <= 57; charCode++) {
      values[charCode] = charCode - 48 + 52;
    }
    values[43] = 62;
    values[47] = 63;
    return values;
  }

  // src/api/gramjs/methods/sctpSignaling.ts
  var SCTP_PORT = 5e3;
  var SCTP_RECEIVE_WINDOW = 5242880;
  var SCTP_MAX_PENDING_PEER_DATA_CHUNKS = 256;
  var SCTP_MAX_PENDING_PEER_DATA_BYTES = 1048576;
  var SCTP_MAX_PENDING_PEER_TSN_GAP = 1024;
  var SCTP_INIT_RETRY_DELAY = 1e3;
  var SCTP_MAX_INIT_RETRY_DELAY = 8e3;
  var SCTP_STREAM_ID = 0;
  var SCTP_BINARY_PPID = 53;
  var SCTP_INIT = 1;
  var SCTP_INIT_ACK = 2;
  var SCTP_SACK = 3;
  var SCTP_HEARTBEAT = 4;
  var SCTP_HEARTBEAT_ACK = 5;
  var SCTP_ABORT = 6;
  var SCTP_STATE_COOKIE = 7;
  var SCTP_COOKIE_ECHO = 10;
  var SCTP_COOKIE_ACK = 11;
  var SCTP_DATA = 0;
  var CRC32C_TABLE = createCrc32cTable();
  var SctpSignaling = class {
    constructor(isInitiator) {
      this.isInitiator = isInitiator;
    }
    localTag = generateUint32();
    localTsn = generateUint32();
    localSsn = 0;
    peerTag;
    peerInitialTsn;
    peerCumulativeTsn;
    initSent = false;
    initSentAt = 0;
    initRetryCount = 0;
    isEstablished = false;
    cookie = new Uint8Array(0);
    pendingPayloads = [];
    pendingPackets = [];
    pendingPeerData = /* @__PURE__ */ new Map();
    pendingPeerDataSize = 0;
    reassembly;
    wrapPayload(payload) {
      if (this.isEstablished && this.peerTag !== void 0) {
        return Array.from(this.createDataPacket(payload));
      }
      this.pendingPayloads.push(payload);
      if (!this.isInitiator) {
        return void 0;
      }
      if (!this.initSent) {
        return this.createInitRetryPacket();
      }
      if (this.shouldRetryInit()) {
        logSctp("INIT retrying", {
          retryCount: this.initRetryCount,
          pendingPayloadCount: this.pendingPayloads.length
        });
        return this.createInitRetryPacket();
      }
      return void 0;
    }
    shouldRetryInit() {
      if (!this.initSentAt || this.peerTag !== void 0) {
        return false;
      }
      return Date.now() - this.initSentAt >= this.getInitRetryDelay();
    }
    getInitRetryDelay() {
      if (!this.initRetryCount) {
        return SCTP_INIT_RETRY_DELAY;
      }
      return Math.min(SCTP_INIT_RETRY_DELAY * 2 ** (this.initRetryCount - 1), SCTP_MAX_INIT_RETRY_DELAY);
    }
    createInitRetryPacket() {
      this.initSent = true;
      this.initSentAt = Date.now();
      this.initRetryCount++;
      return Array.from(this.createInitPacket());
    }
    drainPackets() {
      const result = this.pendingPackets;
      this.pendingPackets = [];
      return result;
    }
    receive(packet) {
      const payloads = [];
      if (packet.length < 12) {
        logSctp("packet dropped: too short", {
          length: packet.length
        });
        return payloads;
      }
      if (!hasValidSctpChecksum(packet)) {
        logSctp("packet dropped: invalid CRC32C", {
          length: packet.length,
          sourcePort: new DataView(packet.buffer, packet.byteOffset, packet.byteLength).getUint16(0, false),
          destinationPort: new DataView(packet.buffer, packet.byteOffset, packet.byteLength).getUint16(2, false),
          verificationTag: readUint32BE(packet, 4)
        });
        return payloads;
      }
      const chunks = parseSctpChunks(packet);
      chunks.forEach((chunk) => {
        if (!this.validateVerificationTag(packet, chunk.type)) {
          logSctp("chunk dropped: invalid verification tag", {
            chunkType: chunk.type,
            verificationTag: readUint32BE(packet, 4),
            expectedVerificationTag: chunk.type === SCTP_INIT ? 0 : this.localTag
          });
          return;
        }
        if (chunk.type === SCTP_INIT) {
          this.handleInit(chunk.body);
        } else if (chunk.type === SCTP_INIT_ACK) {
          this.handleInitAck(chunk.body);
        } else if (chunk.type === SCTP_COOKIE_ECHO) {
          if (!this.validateCookieEcho(chunk.body)) {
            logSctp("COOKIE_ECHO ignored: invalid cookie", {
              cookieLength: chunk.body.length,
              expectedCookieLength: this.cookie.length
            });
            return;
          }
          this.pendingPackets.push(Array.from(this.createPacket(SCTP_COOKIE_ACK, 0, new Uint8Array(0))));
          this.markEstablished();
        } else if (chunk.type === SCTP_COOKIE_ACK) {
          this.markEstablished();
        } else if (chunk.type === SCTP_DATA) {
          payloads.push(...this.handleData(chunk.flags, chunk.body));
        } else if (chunk.type === SCTP_SACK) {
          this.handleSack(chunk.body);
        } else if (chunk.type === SCTP_HEARTBEAT) {
          this.pendingPackets.push(Array.from(this.createPacket(SCTP_HEARTBEAT_ACK, 0, chunk.body)));
        } else if (chunk.type === SCTP_HEARTBEAT_ACK) {
        } else if (chunk.type === SCTP_ABORT) {
          logSctp("ABORT received; resetting association", {
            bodyLength: chunk.body.length
          });
          this.resetAssociation();
        } else {
          logSctp("chunk ignored: unsupported type", {
            chunkType: chunk.type,
            flags: chunk.flags,
            bodyLength: chunk.body.length
          });
        }
      });
      return payloads;
    }
    validateCookieEcho(cookie) {
      return Boolean(this.cookie.length && buffersEqual(cookie, this.cookie));
    }
    validateVerificationTag(packet, chunkType) {
      const verificationTag = readUint32BE(packet, 4);
      if (chunkType === SCTP_INIT) {
        return verificationTag === 0;
      }
      return verificationTag === this.localTag;
    }
    handleInit(body) {
      if (body.length < 16) {
        logSctp("INIT ignored: body too short", {
          bodyLength: body.length
        });
        return;
      }
      const bodyView = new DataView(body.buffer, body.byteOffset, body.byteLength);
      this.peerTag = bodyView.getUint32(0, false);
      this.peerInitialTsn = bodyView.getUint32(12, false);
      this.peerCumulativeTsn = this.peerInitialTsn - 1 >>> 0;
      this.initSent = true;
      this.cookie = this.createCookie();
      this.pendingPackets.push(Array.from(this.createInitAckPacket()));
    }
    handleInitAck(body) {
      if (body.length < 16) {
        logSctp("INIT_ACK ignored: body too short", {
          bodyLength: body.length
        });
        return;
      }
      const bodyView = new DataView(body.buffer, body.byteOffset, body.byteLength);
      this.peerTag = bodyView.getUint32(0, false);
      this.peerInitialTsn = bodyView.getUint32(12, false);
      this.peerCumulativeTsn = this.peerInitialTsn - 1 >>> 0;
      const cookie = findSctpParameter(body.slice(16), SCTP_STATE_COOKIE);
      if (cookie) {
        this.pendingPackets.push(Array.from(this.createPacket(SCTP_COOKIE_ECHO, 0, cookie)));
      } else {
        logSctp("INIT_ACK ignored: missing state cookie", {
          bodyLength: body.length
        });
      }
    }
    handleData(flags, body) {
      if (body.length < 12) {
        logSctp("DATA ignored: body too short", {
          bodyLength: body.length
        });
        return [];
      }
      const bodyView = new DataView(body.buffer, body.byteOffset, body.byteLength);
      const tsn = bodyView.getUint32(0, false);
      const streamId = bodyView.getUint16(4, false);
      const ppid = bodyView.getUint32(8, false);
      if (streamId !== SCTP_STREAM_ID || ppid !== SCTP_BINARY_PPID) {
        logSctp("DATA ignored: unsupported stream or PPID", {
          streamId,
          ppid,
          expectedStreamId: SCTP_STREAM_ID,
          expectedPpid: SCTP_BINARY_PPID
        });
        return [];
      }
      const expectedTsn = this.getNextPeerTsn();
      if (expectedTsn !== void 0 && tsn !== expectedTsn) {
        if (isTsnAfter(tsn, expectedTsn)) {
          this.bufferPendingPeerData(tsn, flags, body, expectedTsn);
        } else {
          logSctp("DATA ignored: duplicate TSN", {
            tsn,
            peerCumulativeTsn: this.peerCumulativeTsn,
            expectedTsn
          });
        }
        this.pendingPackets.push(Array.from(this.createSackPacket()));
        return [];
      }
      return this.acceptData(tsn, flags, body);
    }
    acceptData(tsn, flags, body) {
      const payloads = [];
      let currentTsn = tsn;
      let currentFlags = flags;
      let currentBody = body;
      while (true) {
        const payload = this.readDataPayload(currentTsn, currentFlags, currentBody);
        if (payload) {
          payloads.push(payload);
        }
        const nextTsn = this.getNextPeerTsn();
        const nextChunk = nextTsn === void 0 ? void 0 : this.pendingPeerData.get(nextTsn);
        if (nextTsn === void 0 || !nextChunk) {
          break;
        }
        this.deletePendingPeerData(nextTsn);
        currentTsn = nextTsn;
        currentFlags = nextChunk.flags;
        currentBody = nextChunk.body;
      }
      this.pendingPackets.push(Array.from(this.createSackPacket()));
      return payloads;
    }
    readDataPayload(tsn, flags, body) {
      this.markEstablished();
      this.peerCumulativeTsn = tsn;
      const userData = body.slice(12);
      const isBegin = Boolean(flags & 2);
      const isEnd = Boolean(flags & 1);
      if (isBegin && isEnd) {
        return userData;
      }
      if (isBegin) {
        this.reassembly = [userData];
        return void 0;
      }
      if (!this.reassembly) {
        logSctp("DATA ignored: missing reassembly start", {
          flags,
          tsn
        });
        return void 0;
      }
      this.reassembly.push(userData);
      if (!isEnd) {
        return void 0;
      }
      const result = concat(...this.reassembly);
      this.reassembly = void 0;
      return result;
    }
    handleSack(body) {
      if (body.length < 12) {
        logSctp("SACK ignored: body too short", {
          bodyLength: body.length
        });
        return;
      }
      this.markEstablished();
    }
    getNextPeerTsn() {
      if (this.peerCumulativeTsn === void 0) {
        return void 0;
      }
      return this.peerCumulativeTsn + 1 >>> 0;
    }
    bufferPendingPeerData(tsn, flags, body, expectedTsn) {
      if (this.pendingPeerData.has(tsn)) {
        logSctp("DATA ignored: already buffered TSN", {
          tsn,
          expectedTsn,
          pendingCount: this.pendingPeerData.size,
          pendingBytes: this.pendingPeerDataSize
        });
        return;
      }
      const tsnGap = getForwardTsnGap(tsn, expectedTsn);
      if (tsnGap > SCTP_MAX_PENDING_PEER_TSN_GAP || this.pendingPeerData.size >= SCTP_MAX_PENDING_PEER_DATA_CHUNKS || this.pendingPeerDataSize + body.length > SCTP_MAX_PENDING_PEER_DATA_BYTES) {
        logSctp("DATA ignored: TSN gap buffer full", {
          tsn,
          peerCumulativeTsn: this.peerCumulativeTsn,
          expectedTsn,
          tsnGap,
          pendingCount: this.pendingPeerData.size,
          pendingBytes: this.pendingPeerDataSize
        });
        return;
      }
      this.pendingPeerData.set(tsn, { flags, body });
      this.pendingPeerDataSize += body.length;
      logSctp("DATA buffered: TSN gap", {
        tsn,
        peerCumulativeTsn: this.peerCumulativeTsn,
        expectedTsn,
        tsnGap,
        pendingCount: this.pendingPeerData.size,
        pendingBytes: this.pendingPeerDataSize
      });
    }
    deletePendingPeerData(tsn) {
      const chunk = this.pendingPeerData.get(tsn);
      if (!chunk) {
        return;
      }
      this.pendingPeerDataSize -= chunk.body.length;
      this.pendingPeerData.delete(tsn);
    }
    clearPendingPeerData() {
      this.pendingPeerData.clear();
      this.pendingPeerDataSize = 0;
    }
    flushPendingPayloads() {
      if (this.peerTag === void 0) {
        return;
      }
      const payloads = this.pendingPayloads;
      this.pendingPayloads = [];
      payloads.forEach((payload) => {
        this.pendingPackets.push(Array.from(this.createDataPacket(payload)));
      });
    }
    markEstablished() {
      if (this.isEstablished) {
        return;
      }
      this.isEstablished = true;
      this.flushPendingPayloads();
    }
    resetAssociation() {
      this.localTag = generateUint32();
      this.localTsn = generateUint32();
      this.localSsn = 0;
      this.peerTag = void 0;
      this.peerInitialTsn = void 0;
      this.peerCumulativeTsn = void 0;
      this.initSent = false;
      this.initSentAt = 0;
      this.initRetryCount = 0;
      this.isEstablished = false;
      this.cookie = new Uint8Array(0);
      this.pendingPayloads = [];
      this.pendingPackets = [];
      this.clearPendingPeerData();
      this.reassembly = void 0;
    }
    createInitPacket() {
      const body = new Uint8Array(16);
      const bodyView = new DataView(body.buffer);
      bodyView.setUint32(0, this.localTag, false);
      bodyView.setUint32(4, SCTP_RECEIVE_WINDOW, false);
      bodyView.setUint16(8, 65535, false);
      bodyView.setUint16(10, 65535, false);
      bodyView.setUint32(12, this.localTsn, false);
      return this.createPacket(SCTP_INIT, 0, body, 0);
    }
    createInitAckPacket() {
      const body = new Uint8Array(16);
      const bodyView = new DataView(body.buffer);
      bodyView.setUint32(0, this.localTag, false);
      bodyView.setUint32(4, SCTP_RECEIVE_WINDOW, false);
      bodyView.setUint16(8, 65535, false);
      bodyView.setUint16(10, 65535, false);
      bodyView.setUint32(12, this.localTsn, false);
      return this.createPacket(SCTP_INIT_ACK, 0, concat(
        body,
        createSctpParameter(SCTP_STATE_COOKIE, this.cookie)
      ));
    }
    createDataPacket(payload) {
      const body = new Uint8Array(12 + payload.length);
      const bodyView = new DataView(body.buffer);
      bodyView.setUint32(0, this.localTsn, false);
      this.localTsn = this.localTsn + 1 >>> 0;
      bodyView.setUint16(4, SCTP_STREAM_ID, false);
      bodyView.setUint16(6, this.localSsn, false);
      this.localSsn = this.localSsn + 1 & 65535;
      bodyView.setUint32(8, SCTP_BINARY_PPID, false);
      body.set(payload, 12);
      return this.createPacket(SCTP_DATA, 3, body);
    }
    createSackPacket() {
      const body = new Uint8Array(12);
      const bodyView = new DataView(body.buffer);
      bodyView.setUint32(0, this.peerCumulativeTsn || 0, false);
      bodyView.setUint32(4, SCTP_RECEIVE_WINDOW, false);
      bodyView.setUint16(8, 0, false);
      bodyView.setUint16(10, 0, false);
      return this.createPacket(SCTP_SACK, 0, body);
    }
    createPacket(type, flags, body, verificationTag = this.peerTag || 0) {
      const chunk = createSctpChunk(type, flags, body);
      const packet = new Uint8Array(12 + chunk.length);
      const packetView = new DataView(packet.buffer);
      packetView.setUint16(0, SCTP_PORT, false);
      packetView.setUint16(2, SCTP_PORT, false);
      packetView.setUint32(4, verificationTag, false);
      packet.set(chunk, 12);
      packetView.setUint32(8, crc32c(packet), true);
      return packet;
    }
    createCookie() {
      const cookie = new Uint8Array(16);
      const cookieView = new DataView(cookie.buffer);
      cookieView.setUint32(0, this.localTag, false);
      cookieView.setUint32(4, this.peerTag || 0, false);
      cookieView.setUint32(8, this.localTsn, false);
      cookieView.setUint32(12, this.peerInitialTsn || 0, false);
      return cookie;
    }
  };
  function createSctpChunk(type, flags, body) {
    const length = 4 + body.length;
    const paddedLength = align4(length);
    const chunk = new Uint8Array(paddedLength);
    const chunkView = new DataView(chunk.buffer);
    chunk[0] = type;
    chunk[1] = flags;
    chunkView.setUint16(2, length, false);
    chunk.set(body, 4);
    return chunk;
  }
  function createSctpParameter(type, value) {
    const length = 4 + value.length;
    const parameter = new Uint8Array(align4(length));
    const parameterView = new DataView(parameter.buffer);
    parameterView.setUint16(0, type, false);
    parameterView.setUint16(2, length, false);
    parameter.set(value, 4);
    return parameter;
  }
  function findSctpParameter(parameters, type) {
    const parametersView = new DataView(parameters.buffer, parameters.byteOffset, parameters.byteLength);
    let offset = 0;
    while (offset + 4 <= parameters.length) {
      const parameterType = parametersView.getUint16(offset, false);
      const length = parametersView.getUint16(offset + 2, false);
      if (length < 4 || offset + length > parameters.length) {
        return void 0;
      }
      if (parameterType === type) {
        return parameters.slice(offset + 4, offset + length);
      }
      offset += align4(length);
    }
    return void 0;
  }
  function parseSctpChunks(packet) {
    const chunks = [];
    const packetView = new DataView(packet.buffer, packet.byteOffset, packet.byteLength);
    let offset = 12;
    while (offset + 4 <= packet.length) {
      const type = packet[offset];
      const flags = packet[offset + 1];
      const length = packetView.getUint16(offset + 2, false);
      if (length < 4 || offset + length > packet.length) {
        break;
      }
      chunks.push({
        type,
        flags,
        body: packet.slice(offset + 4, offset + length)
      });
      offset += align4(length);
    }
    return chunks;
  }
  function isSctpPacket(packet) {
    if (packet.length < 12) {
      return false;
    }
    const packetView = new DataView(packet.buffer, packet.byteOffset, packet.byteLength);
    return packet.length >= 12 && packetView.getUint16(0, false) === SCTP_PORT && packetView.getUint16(2, false) === SCTP_PORT;
  }
  function hasValidSctpChecksum(packet) {
    return isSctpPacket(packet) && readUint32LE(packet, 8) === crc32c(packet);
  }
  function align4(value) {
    return value + 3 & ~3;
  }
  function generateUint32() {
    const values = new Uint32Array(1);
    crypto.getRandomValues(values);
    return values[0] >>> 0;
  }
  function isTsnAfter(tsn, expectedTsn) {
    return tsn - expectedTsn >>> 0 < 2147483648;
  }
  function getForwardTsnGap(tsn, expectedTsn) {
    return tsn - expectedTsn >>> 0;
  }
  function createCrc32cTable() {
    const table = [];
    for (let i = 0; i < 256; i++) {
      let value = i;
      for (let bit = 0; bit < 8; bit++) {
        value = value & 1 ? 2197175160 ^ value >>> 1 : value >>> 1;
      }
      table[i] = value >>> 0;
    }
    return table;
  }
  function crc32c(data) {
    const buffer = copy(data);
    writeUint32LE(buffer, 0, 8);
    let crc2 = 4294967295;
    for (let i = 0; i < buffer.length; i++) {
      crc2 = CRC32C_TABLE[(crc2 ^ buffer[i]) & 255] ^ crc2 >>> 8;
    }
    return ~crc2 >>> 0;
  }
  function logSctp(message, data) {
    if (!DEBUG_CALLS) {
      return;
    }
    console.debug(`[PhoneCall][SCTP] ${message}`, data || {});
  }

  // cipher.ts
  var MAX_SIGNALING_INPUT_BYTES = 1024 * 1024;
  var MAX_SIGNALING_BODY_BYTES = 128 * 1024;
  var MAX_SIGNALING_OUTPUT_BYTES = 2 * 1024 * 1024;
  var GZIP_FOOTER_BYTES = 8;
  var GZIP_SIZE_BYTES = 4;
  var sha256 = async (data) => new Uint8Array(await crypto.subtle.digest("SHA-256", data));
  async function crypt(key, iv, data) {
    const aes = await crypto.subtle.importKey("raw", key, { name: "AES-CTR" }, false, ["encrypt"]);
    return new Uint8Array(await crypto.subtle.encrypt({ name: "AES-CTR", counter: iv, length: 128 }, aes, data));
  }
  var CallCipher = class {
    constructor(authKey, isOutgoing) {
      this.authKey = authKey;
      this.isOutgoing = isOutgoing;
      if (authKey.length !== 256) throw Error("Invalid call key");
      this.sctp = new SctpSignaling(isOutgoing);
    }
    sctp;
    seq = 0;
    maxInboundSeq = 0;
    inboundSeqs = /* @__PURE__ */ new Set();
    isDestroyed = false;
    shouldUseSctp = true;
    waitForState = Promise.resolve();
    destroy() {
      this.isDestroyed = true;
      this.authKey.fill(0);
    }
    async calcKey(msgKey, isClient) {
      if (!this.authKey) {
        throw new Error("Auth key unset");
      }
      const x = 128 + (this.isOutgoing !== isClient ? 8 : 0);
      const [sha256a, sha256b] = await Promise.all([
        sha256(concat(msgKey, this.authKey.slice(x, x + 36))),
        sha256(concat(this.authKey.slice(x + 40, x + 76), msgKey))
      ]);
      return {
        key: concat(sha256a.slice(0, 8), sha256b.slice(8, 24), sha256a.slice(24, 32)),
        iv: concat(sha256b.slice(0, 4), sha256a.slice(8, 16), sha256b.slice(24, 28))
      };
    }
    async encode(data) {
      if (!this.authKey) return void 0;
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
    async decode(data) {
      if (this.isDestroyed || data.length > MAX_SIGNALING_INPUT_BYTES) {
        return void 0;
      }
      if (!this.authKey) {
        await this.waitForState;
        if (this.isDestroyed || !this.authKey) {
          return void 0;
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
    async decodeBody(body) {
      if (body.length < 21 || body.length > MAX_SIGNALING_BODY_BYTES) {
        return void 0;
      }
      const authKey = this.authKey;
      if (!authKey) {
        return void 0;
      }
      const msgKey = body.slice(0, 16);
      const encryptedData = body.slice(16);
      const { key, iv } = await this.calcKey(msgKey, false);
      const decrypted = await crypt(key, iv, encryptedData);
      const x = 128 + (this.isOutgoing ? 8 : 0);
      const msgKeyLarge = await sha256(concat(authKey.slice(88 + x, 88 + x + 32), decrypted));
      if (!compareBuffersConstantTime(msgKey, msgKeyLarge.slice(8, 24))) {
        return void 0;
      }
      if (decrypted.length < 4) {
        return void 0;
      }
      const inboundSeq = readUint32BE(decrypted);
      if (!this.shouldAcceptInboundSeq(inboundSeq)) {
        return void 0;
      }
      this.markInboundSeq(inboundSeq);
      const message = decrypted.slice(4);
      try {
        let payload = message;
        if (message[0] === 31 && message[1] === 139) {
          if (message.length < GZIP_FOOTER_BYTES) return void 0;
          const outputLength = readUint32LE(message, message.length - GZIP_SIZE_BYTES);
          if (!outputLength || outputLength > MAX_SIGNALING_OUTPUT_BYTES) return void 0;
          payload = gunzipSync(message, { out: new Uint8Array(outputLength + 1) });
          if (payload.length !== outputLength) return void 0;
        }
        return JSON.parse(bufferToUtf8(payload));
      } catch {
        return void 0;
      }
    }
    shouldAcceptInboundSeq(seq) {
      return Boolean(seq && seq > this.maxInboundSeq - 64 && !this.inboundSeqs.has(seq));
    }
    markInboundSeq(seq) {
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
  };

  // entry.ts
  var cipher;
  var queue = Promise.resolve();
  var active = false;
  var ready = false;
  var pending = [];
  var native = (type, data = {}) => {
    window.webkit.messageHandlers.call.postMessage({ type, ...data });
  };
  var from64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  var to64 = (a) => btoa(String.fromCharCode(...a));
  function flush() {
    if (!active || !cipher) return;
    for (const packet of cipher.drainSignalingData()) native("signal", { data: to64(packet) });
  }
  function refreshVideos() {
    const streams = getStreams();
    const remote = document.getElementById("remote");
    const local = document.getElementById("local");
    const stream = streams?.video || streams?.presentation;
    if (stream && remote.srcObject !== stream) {
      remote.srcObject = stream;
      remote.play().catch(() => {
      });
    }
    if (streams?.ownVideo && local.srcObject !== streams.ownVideo) {
      local.srcObject = streams.ownVideo;
      local.play().catch(() => {
      });
    }
    remote.style.visibility = stream?.getVideoTracks().some((t) => t.enabled && t.readyState === "live") ? "visible" : "hidden";
  }
  async function start(params) {
    if (active) return;
    active = true;
    ready = false;
    try {
      cipher = new CallCipher(from64(params.key), params.outgoing);
      await joinPhoneCall(params.servers, (message) => {
        queue = queue.then(async () => {
          if (!active || !cipher) return;
          const packet = await cipher.encode(message);
          if (active && packet) native("signal", { data: to64(packet) });
          flush();
        }).catch(() => native("error"));
      }, params.outgoing, params.video, params.allowP2P, (event) => {
        if (!active) return;
        refreshVideos();
        if (event.connectionState) native("connection", { state: event.connectionState });
      });
      const streams = getStreams();
      if (!streams?.ownAudio?.getAudioTracks().some((t) => t.enabled)) throw Error("Microphone unavailable");
      if (params.video && !streams?.ownVideo?.getVideoTracks().some((t) => t.enabled)) throw Error("Camera unavailable");
      ready = true;
      for (const data of pending.splice(0)) receive(data);
      refreshVideos();
      native("started");
    } catch {
      stop();
      native("error");
    }
  }
  function receive(data) {
    if (!active || !cipher) return;
    if (!ready) {
      if (pending.length < 128) pending.push(data);
      else native("error");
      return;
    }
    queue = queue.then(async () => {
      if (!active || !cipher) return;
      const messages = await cipher.decode(Array.from(from64(data)));
      if (!active) return;
      flush();
      for (const message of Array.isArray(messages) ? messages : [messages]) {
        if (message) await processSignalingMessage(message);
      }
      refreshVideos();
    }).catch(() => native("error"));
  }
  async function mute(value) {
    await toggleStreamP2p("audio", !value);
    native("muted", { value });
  }
  async function camera(value) {
    await toggleStreamP2p("video", value);
    const actual = getStreams()?.ownVideo?.getVideoTracks().some((t) => t.enabled) || false;
    refreshVideos();
    native("camera", { value: actual });
  }
  async function flip() {
    await switchCameraInputP2p();
    refreshVideos();
  }
  function stop() {
    active = false;
    ready = false;
    pending = [];
    stopPhoneCall();
    cipher?.destroy();
    cipher = void 0;
    for (const id of ["remote", "local"]) document.getElementById(id).srcObject = null;
  }
  window.addEventListener("pagehide", stop);
  window.addEventListener("unhandledrejection", () => native("error"));
  window.addEventListener("load", () => native("loaded"));
  return __toCommonJS(entry_exports);
})();
