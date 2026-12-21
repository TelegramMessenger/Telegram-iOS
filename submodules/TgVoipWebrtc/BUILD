load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@rules_shell//shell:sh_test.bzl", "sh_test")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_swift//swift:swift_interop_hint.bzl", "swift_interop_hint")

# A debug build of the app, as `//third-party/webrtc:debug_build`: host builds (tgcalls_core, the broadcast runner)
# always define NDEBUG, as every host test's copts here do.
config_setting(
    name = "debug_build",
    values = {
        "compilation_mode": "dbg",
    },
    constraint_values = ["@platforms//os:ios"],
)

config_setting(
    name = "is_macos",
    constraint_values = ["@platforms//os:macos"],
)

optimization_flags = select({
    ":debug_build": [
    ],
    "//conditions:default": ["-DNDEBUG"],
})

# The custom-transport engines, which build their own media channels and networking on WebRTC's internals rather than
# on PeerConnection: GroupInstanceCustomImpl (the custom group engine) and InstanceV2Impl (call versions
# 7.0.0-13.0.0). Each switch gates every reference to its engine (TGCALLS_ENABLE_CUSTOM_GROUP_ENGINE,
# TGCALLS_ENABLE_CUSTOM_P2P_ENGINE); the PeerConnection engines (10/11, 14, 18/19, GroupInstanceReferenceImpl) build
# without either.
TGCALLS_CUSTOM_GROUP_ENGINE = True
TGCALLS_CUSTOM_P2P_ENGINE = True

tgcalls_custom_engine_shared_sources = [
    "tgcalls/tgcalls/ChannelManager.cpp",
    "tgcalls/tgcalls/SctpDataChannelProviderInterfaceImpl.cpp",
]

tgcalls_custom_group_engine_sources = [
    "tgcalls/tgcalls/group/GroupInstanceCustomImpl.cpp",
    "tgcalls/tgcalls/group/GroupNetworkManager.cpp",
]

tgcalls_custom_p2p_engine_sources = [
    "tgcalls/tgcalls/v2/ContentNegotiation.cpp",
    "tgcalls/tgcalls/v2/InstanceV2Impl.cpp",
    "tgcalls/tgcalls/v2/NativeNetworkingImpl.cpp",
]

tgcalls_custom_engine_sources = (
    (tgcalls_custom_engine_shared_sources if TGCALLS_CUSTOM_GROUP_ENGINE or TGCALLS_CUSTOM_P2P_ENGINE else []) +
    (tgcalls_custom_group_engine_sources if TGCALLS_CUSTOM_GROUP_ENGINE else []) +
    (tgcalls_custom_p2p_engine_sources if TGCALLS_CUSTOM_P2P_ENGINE else [])
)

# Defines, not copts: they reach the targets that depend on tgcalls_core (the CLI) too.
tgcalls_custom_engine_defines = (
    (["TGCALLS_ENABLE_CUSTOM_GROUP_ENGINE=1"] if TGCALLS_CUSTOM_GROUP_ENGINE else []) +
    (["TGCALLS_ENABLE_CUSTOM_P2P_ENGINE=1"] if TGCALLS_CUSTOM_P2P_ENGINE else [])
)

_WASM_CORE_COMMON_SRCS = [
    "tgcalls/tgcalls/v2wasm/ReferenceCallCore.cpp",
    "tgcalls/tgcalls/v2wasm/ReferenceCallCore.h",
    "tgcalls/tgcalls/v2wasm/CallCoreABI.h",
    "tgcalls/tgcalls/v2wasm/CoreFactory.h",
    "tgcalls/tgcalls/v2wasm/SignalingFraming.cpp",
    "tgcalls/tgcalls/v2wasm/SignalingFraming.h",
    "tgcalls/tgcalls/v2wasm/CoreGzip.cpp",
    "tgcalls/tgcalls/v2wasm/CoreGzip.h",
    "tgcalls/tgcalls/v2wasm/CoreBase64.h",
    "tgcalls/tgcalls/v2wasm/wasm_module_entry.cpp",
    "tgcalls/tgcalls/third-party/json11.cpp",
    "tgcalls/tgcalls/third-party/json11.hpp",
]

# {extra_srcs} = per-module factory (+ variant) TUs, one absolute-ish path
# per line ending in " \\".
# NOTE: --strip-all removes the wasm name section (~86% of the module: 996 KB
# -> 172 KB, measured 2026-07-03). Cost: WAMR trap backtraces show function
# indices instead of names. Drop the flag locally when debugging a module
# trap.
# NOTE: -Oz -flto (default wasm-ld LTO level; --lto-O3 measured 8 KB BIGGER)
# takes the reference module to 129 KB. The size-over-speed trade is free
# here: the module is interpreter-run control-plane code (~10 Hz, KB-scale
# payloads).
_WASM_CORE_CMD = """
set -e
SDK_CLANG="$(execpath {sdk}//:bin/clang++)"
SDK_DIR="$$(cd "$$(dirname "$$SDK_CLANG")/.." && pwd)"
"$$SDK_CLANG" --target=wasm32-wasip1 --sysroot="$$SDK_DIR/share/wasi-sysroot" \\
    -std=c++20 -Oz -flto -fno-exceptions -fno-rtti \\
    -mexec-model=reactor -Wl,--no-entry,--strip-all \\
    -Isubmodules/TgVoipWebrtc/tgcalls/tgcalls \\
    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/ReferenceCallCore.cpp \\
    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/SignalingFraming.cpp \\
    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/CoreGzip.cpp \\
    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/wasm_module_entry.cpp \\
    submodules/TgVoipWebrtc/tgcalls/tgcalls/third-party/json11.cpp \\
{extra_srcs}    -o $@
"""

_WASM_REFERENCE_EXTRA_SRCS = """    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/reference_core_factory.cpp \\
"""

genrule(
    name = "reference_core_wasm",
    srcs = _WASM_CORE_COMMON_SRCS + [
        "tgcalls/tgcalls/v2wasm/reference_core_factory.cpp",
    ] + select({
        "@platforms//os:linux": ["@wasi_sdk_linux//:all_files"],
        "//conditions:default": ["@wasi_sdk_macos//:all_files"],
    }),
    outs = ["reference-core-abi1.wasm"],
    cmd_bash = select({
        "@platforms//os:linux": _WASM_CORE_CMD.format(sdk = "@wasi_sdk_linux", extra_srcs = _WASM_REFERENCE_EXTRA_SRCS),
        "//conditions:default": _WASM_CORE_CMD.format(sdk = "@wasi_sdk_macos", extra_srcs = _WASM_REFERENCE_EXTRA_SRCS),
    }),
    tools = select({
        "@platforms//os:linux": ["@wasi_sdk_linux//:bin/clang++"],
        "//conditions:default": ["@wasi_sdk_macos//:bin/clang++"],
    }),
    visibility = ["//visibility:public"],
)

_WASM_VARIANT_EXTRA_SRCS = """    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/VariantCallCore.cpp \\
    submodules/TgVoipWebrtc/tgcalls/tgcalls/v2wasm/variant_core_factory.cpp \\
"""

genrule(
    name = "variant_core_wasm",
    srcs = _WASM_CORE_COMMON_SRCS + [
        "tgcalls/tgcalls/v2wasm/VariantCallCore.cpp",
        "tgcalls/tgcalls/v2wasm/VariantCallCore.h",
        "tgcalls/tgcalls/v2wasm/variant_core_factory.cpp",
    ] + select({
        "@platforms//os:linux": ["@wasi_sdk_linux//:all_files"],
        "//conditions:default": ["@wasi_sdk_macos//:all_files"],
    }),
    outs = ["variant-core-abi1.wasm"],
    cmd_bash = select({
        "@platforms//os:linux": _WASM_CORE_CMD.format(sdk = "@wasi_sdk_linux", extra_srcs = _WASM_VARIANT_EXTRA_SRCS),
        "//conditions:default": _WASM_CORE_CMD.format(sdk = "@wasi_sdk_macos", extra_srcs = _WASM_VARIANT_EXTRA_SRCS),
    }),
    tools = select({
        "@platforms//os:linux": ["@wasi_sdk_linux//:bin/clang++"],
        "//conditions:default": ["@wasi_sdk_macos//:bin/clang++"],
    }),
    visibility = ["//visibility:public"],
)

# Converts the reference module into a C++ byte array so it ships inside the
# binary. Production builds have no filesystem loader (see
# TGCALLS_ALLOW_EXTERNAL_WASM_CORE), so this is the only module they can run.
genrule(
    name = "reference_core_embedded_src",
    srcs = [
        ":reference_core_wasm",
        "tools/wasm_to_source.py",
    ],
    outs = ["ReferenceCoreEmbedded.cpp"],
    cmd = "python3 $(location tools/wasm_to_source.py) $(location :reference_core_wasm) $@",
    visibility = ["//visibility:public"],
)

sources = glob([
    "Sources/**/*.m",
    "Sources/**/*.mm",
    "Sources/**/*.h",
    "tgcalls/tgcalls/**/*.h",
    "tgcalls/tgcalls/**/*.hpp",
    "tgcalls/tgcalls/**/*.cpp",
    "tgcalls/tgcalls/**/*.mm",
    "tgcalls/tgcalls/**/*.m",
], allow_empty=True, exclude = [
    "tgcalls/tgcalls/legacy/**",
    "tgcalls/tgcalls/platform/tdesktop/**",
    "tgcalls/tgcalls/platform/android/**",
    "tgcalls/tgcalls/platform/windows/**",
    "tgcalls/tgcalls/platform/uwp/**",
    "tgcalls/tgcalls/platform/darwin/SQueue*",
    "tgcalls/tgcalls/platform/darwin/macOS/**",
    "tgcalls/tgcalls/platform/darwin/VideoCameraCapturerMac.*",
    "tgcalls/tgcalls/platform/darwin/VideoMetalViewMac.*",
    "tgcalls/tgcalls/platform/darwin/VideoSampleBufferViewMac.*",
    "tgcalls/tgcalls/platform/darwin/GLVideoView.*",
    "tgcalls/tgcalls/platform/darwin/GLVideoViewMac.*",
    "tgcalls/tgcalls/platform/darwin/ScreenCapturer.*",
    "tgcalls/tgcalls/platform/darwin/DesktopSharingCapturer.*",
    "tgcalls/tgcalls/platform/darwin/DesktopCaptureSourceViewMac.*",
    "tgcalls/tgcalls/platform/darwin/DesktopCaptureSourceView.*",
    "tgcalls/tgcalls/platform/darwin/TGCMIODevice.*",
    "tgcalls/tgcalls/platform/darwin/TGCMIOCapturer.*",
    "tgcalls/tgcalls/platform/darwin/VideoCMIOCapture.*",
    "tgcalls/tgcalls/desktop_capturer/**",
])

# AV1 in InstanceV2ReferenceImpl: the SVT-AV1 encoder and its OBU helpers, in the app and in tgcalls_core. Bazel defines
# TGCALLS_ENABLE_AV1 for both; Telegram-Mac's Package.swift build does not, and excludes these files.
av1_sources = [
    "tgcalls/tgcalls/av1/Av1DeviceGate.cpp",
    "tgcalls/tgcalls/av1/Av1EncoderFallback.cpp",
    "tgcalls/tgcalls/av1/Av1Obu.cpp",
    "tgcalls/tgcalls/av1/Av1SendCodec.cpp",
    "tgcalls/tgcalls/av1/Av1VideoCodecFactories.cpp",
    "tgcalls/tgcalls/av1/Av1TopLayerFactory.cpp",
    "tgcalls/tgcalls/av1/Av1TopStreamEncoder.cpp",
    "tgcalls/tgcalls/av1/SvtAv1Encoder.cpp",
]

sources = glob([
    "Sources/**/*.m",
    "Sources/**/*.mm",
    "Sources/**/*.h",
    "tgcalls/tgcalls/**/*.h",
    "tgcalls/tgcalls/**/*.hpp",
    "tgcalls/tgcalls/platform/darwin/**/*.cpp",
    "tgcalls/tgcalls/platform/darwin/**/*.m",
    "tgcalls/tgcalls/platform/darwin/**/*.mm",
    "tgcalls/tgcalls/platform/darwin/**/*.cc",
    "tgcalls/tgcalls/platform/darwin/**/*.c",
    "tgcalls/tgcalls/third-party/**/*.cpp",
    "tgcalls/tgcalls/utils/**/*.cpp",
], allow_empty=True, exclude = [
    "tgcalls/tgcalls/legacy/**",
    "tgcalls/tgcalls/platform/tdesktop/**",
    "tgcalls/tgcalls/platform/android/**",
    "tgcalls/tgcalls/platform/windows/**",
    "tgcalls/tgcalls/platform/uwp/**",
    "tgcalls/tgcalls/platform/darwin/SQueue*",
    "tgcalls/tgcalls/platform/darwin/macOS/**",
    "tgcalls/tgcalls/platform/darwin/VideoCameraCapturerMac.*",
    "tgcalls/tgcalls/platform/darwin/VideoMetalViewMac.*",
    "tgcalls/tgcalls/platform/darwin/VideoSampleBufferViewMac.*",
    "tgcalls/tgcalls/platform/darwin/GLVideoView.*",
    "tgcalls/tgcalls/platform/darwin/GLVideoViewMac.*",
    "tgcalls/tgcalls/platform/darwin/ScreenCapturer.*",
    "tgcalls/tgcalls/platform/darwin/DesktopSharingCapturer.*",
    "tgcalls/tgcalls/platform/darwin/DesktopCaptureSourceViewMac.*",
    "tgcalls/tgcalls/platform/darwin/DesktopCaptureSourceView.*",
    "tgcalls/tgcalls/platform/darwin/TGCMIODevice.*",
    "tgcalls/tgcalls/platform/darwin/TGCMIOCapturer.*",
    "tgcalls/tgcalls/platform/darwin/VideoCMIOCapture.*",
    "tgcalls/tgcalls/desktop_capturer/**",
    "tgcalls/tgcalls/platform/darwin/iOS/CallPlayoutRecorderTest.cpp",
]) + [
    "tgcalls/tgcalls/AudioDeviceHelper.cpp",
    "tgcalls/tgcalls/ChannelManager.cpp",
    "tgcalls/tgcalls/CodecSelectHelper.cpp",
    "tgcalls/tgcalls/CryptoHelper.cpp",
    "tgcalls/tgcalls/EncryptedConnection.cpp",
    "tgcalls/tgcalls/FakeAudioDeviceModule.cpp",
    "tgcalls/tgcalls/FakeVideoTrackSource.cpp",
    "tgcalls/tgcalls/FieldTrialsConfig.cpp",
    "tgcalls/tgcalls/Instance.cpp",
    "tgcalls/tgcalls/LogSinkImpl.cpp",
    "tgcalls/tgcalls/Message.cpp",
    "tgcalls/tgcalls/SctpDataChannelProviderInterfaceImpl.cpp",
    "tgcalls/tgcalls/StaticThreads.cpp",
    "tgcalls/tgcalls/ThreadLocalObject.cpp",
    "tgcalls/tgcalls/TurnCustomizerImpl.cpp",
    "tgcalls/tgcalls/VideoCaptureInterface.cpp",
    "tgcalls/tgcalls/VideoCaptureInterfaceImpl.cpp",

    "tgcalls/tgcalls/group/GroupAv1Decision.cpp",
    "tgcalls/tgcalls/group/GroupAudioCapturePostProcessor.cpp",
    "tgcalls/tgcalls/group/GroupExternalAudio.cpp",
    "tgcalls/tgcalls/group/GroupFrameTransformer.cpp",
    "tgcalls/tgcalls/group/GroupInstanceCustomImpl.cpp",
    "tgcalls/tgcalls/group/GroupInstanceReferenceImpl.cpp",
    "tgcalls/tgcalls/group/GroupJoinPayloadInternal.cpp",
    "tgcalls/tgcalls/group/GroupNetworkManager.cpp",
    "tgcalls/tgcalls/group/GroupOpusDred.cpp",
    "tgcalls/tgcalls/group/GroupReferenceFieldTrials.cpp",
    "tgcalls/tgcalls/group/GroupVideoPayloadTypes.cpp",
    "tgcalls/tgcalls/group/ScreencastSendParameters.cpp",

    "tgcalls/tgcalls/v2/ContentNegotiation.cpp",
    "tgcalls/tgcalls/v2/ExternalSignalingConnection.cpp",
    "tgcalls/tgcalls/v2/InstanceNetworking.cpp",
    "tgcalls/tgcalls/v2/InstanceV2Impl.cpp",
    "tgcalls/tgcalls/v2/InstanceV2CompatImpl.cpp",
    "tgcalls/tgcalls/v2/InstanceV2ReferenceImpl.cpp",
    "tgcalls/tgcalls/v2/MtProtoDtlsTransport.cpp",
    "tgcalls/tgcalls/v2/VideoStatsLog.cpp",
    "tgcalls/tgcalls/v2wasm/ReferenceCallCore.cpp",
    "tgcalls/tgcalls/v2wasm/SignalingFraming.cpp",
    "tgcalls/tgcalls/v2wasm/CoreGzip.cpp",
    "tgcalls/tgcalls/v2wasm/CallCoreHost.cpp",
    "tgcalls/tgcalls/v2wasm/HostCompressionService.cpp",
    "tgcalls/tgcalls/v2wasm/InstanceV2PumpImpl.cpp",
    "tgcalls/tgcalls/v2wasm/NativeCoreBackend.cpp",
    "tgcalls/tgcalls/v2wasm/WamrCoreBackend.cpp",
    ":reference_core_embedded_src",
    "tgcalls/tgcalls/v2/NativeNetworkingImpl.cpp",
    "tgcalls/tgcalls/v2/RawTcpSocket.cpp",
    "tgcalls/tgcalls/v2/ReflectorPort.cpp",
    "tgcalls/tgcalls/v2/ReflectorRelayPortFactory.cpp",
    "tgcalls/tgcalls/v2/Signaling.cpp",
    "tgcalls/tgcalls/v2/SignalingConnection.cpp",
    "tgcalls/tgcalls/v2/SignalingEncryption.cpp",
    "tgcalls/tgcalls/v2/SignalingSctpConnection.cpp",
    "tgcalls/tgcalls/v2/CustomDcSctpSocket.cpp",
    "tgcalls/tgcalls/v2/SignalingTranslator.cpp",
] + av1_sources

# Broadcast audio (the broadcast-out-of-tgcalls work, Plan 3): outside tgcalls, compiled into the app and into the host
# library `broadcast_audio_core` below. tgcalls never includes it.
broadcast_audio_sources = [
    "BroadcastAudio/BroadcastAudioClock.cpp",
    "BroadcastAudio/BroadcastAudioCore.cpp",
    "BroadcastAudio/BroadcastAudioLevels.cpp",
    "BroadcastAudio/BroadcastPlayoutObserver.cpp",
    "BroadcastAudio/BroadcastAudioCoreC.cpp",
]

# Broadcast part parsing and decoding (Plan 4): outside tgcalls like the audio core, compiled into the app and into the
# host library `broadcast_media` below.
broadcast_media_sources = [
    "BroadcastMedia/BroadcastPartHeader.cpp",
    "BroadcastMedia/BroadcastMediaIO.cpp",
    "BroadcastMedia/BroadcastListenerAudio.cpp",
    "BroadcastMedia/BroadcastVideoDecoder.cpp",
    "BroadcastMedia/BroadcastMediaC.cpp",
]

# Live captions in group calls: the audio tap (16 kHz rings per SSRC), compiled into the app and into the host library
# `caption_audio_tap` below. tgcalls never includes it.
call_captions_sources = [
    "CallCaptions/CaptionAudioTap.cpp",
]

sources = sources + broadcast_audio_sources + glob(["BroadcastAudio/*.h"]) + broadcast_media_sources + glob(["BroadcastMedia/*.h"]) + call_captions_sources + glob(["CallCaptions/*.h"]) + [
    # The shared call audio device's mixer (`.cpp` in Sources/ is not globbed); host test below.
    "Sources/SharedAudioDeviceMixer.cpp",
]

objc_library(
    name = "TgVoipWebrtc",
    enable_modules = True,
    module_name = "TgVoipWebrtc",
    srcs = sources,
    hdrs = glob([
        "PublicHeaders/**/*.h",
    ]),
    copts = [
        "-I{}/tgcalls/tgcalls".format(package_name()),
        "-I{}/BroadcastAudio".format(package_name()),
        "-I{}/CallCaptions".format(package_name()),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/webrtc/sdk/objc",
        "-Ithird-party/webrtc/webrtc/sdk/objc/base",
        "-Ithird-party/webrtc/webrtc/sdk/objc/components/renderer/metal",
        "-Ithird-party/webrtc/webrtc/sdk/objc/components/renderer/opengl",
        "-Ithird-party/webrtc/webrtc/sdk/objc/components/video_codec",
        "-Ithird-party/libyuv",
        "-Ithird-party/webrtc/webrtc/sdk/objc/api/video_codec",
        "-Ithird-party/webrtc/absl",
        "-DWEBRTC_IOS",
        "-DWEBRTC_MAC",
        "-DWEBRTC_POSIX",
        "-DRTC_ENABLE_VP9",
        "-DTGVOIP_NAMESPACE=tgvoip_webrtc",
        "-DTGCALLS_ENABLE_AV1=1",
        # Our WebRTC fork has Opus DRED (group/GroupOpusDred.h); builds of tgcalls against another WebRTC do not define it.
        "-DTGCALLS_ENABLE_OPUS_DRED=1",
        # M159's video jitter timing factory (group/SteadyVideoJitterTiming.h); older WebRTCs have none.
        "-DTGCALLS_ENABLE_STEADY_VIDEO_TIMING=1",
        "-std=c++20",
        "-w",
        #"-Werror",
    ] + optimization_flags,
    includes = [
        "PublicHeaders",
    ],
    deps = [
        "//third-party/webrtc",
        "//third-party/webrtc:webrtc_objc",
        "//submodules/MtProtoKit:MtProtoKit",
        "//third-party/boringssl:crypto",
        "//third-party/boringssl:ssl",
        "//submodules/ffmpeg:ffmpeg",
        "//third-party/rnnoise:rnnoise",
        "//third-party/libyuv",
        "//third-party/td:TdBinding",
        "//third-party/wamr:wamr",
        "//third-party/svt-av1:svt_av1",
    ],
    sdk_frameworks = [
        "Foundation",
        "UIKit",
        "AudioToolbox",
        "VideoToolbox",
        "CoreVideo",
        "CoreTelephony",
        "CoreMedia",
        "GLKit",
        "AVFoundation",
    ],
    sdk_dylibs = [
        "libz",
    ],
    visibility = [
        "//visibility:public",
    ],
)

cc_test(
    name = "mtproto_dtls_transport_test",
    srcs = ["tgcalls/tgcalls/v2/MtProtoDtlsTransportTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

av1_test_copts = [
    "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
    "-Ithird-party/webrtc/webrtc",
    "-Ithird-party/webrtc/dependencies",
    "-Ithird-party/webrtc/absl",
    "-Ithird-party/libyuv",
    "-DRTC_ENABLE_VP9",
    "-DTGCALLS_ENABLE_AV1=1",
    "-DNDEBUG",
    "-std=c++20",
    "-w",
] + select({
    "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
    "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
})

av1_test_linkopts = select({
    "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
    "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
})

cc_test(
    name = "svt_av1_encoder_test",
    srcs = ["tgcalls/tgcalls/av1/SvtAv1EncoderTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "av1_round_trip_test",
    srcs = ["tgcalls/tgcalls/av1/Av1RoundTripTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

# The VideoToolbox AV1 decoder's core for the host test; the app compiles the same file through the platform/darwin
# glob above.
cc_library(
    name = "av1_videotoolbox_decoder",
    srcs = ["tgcalls/tgcalls/platform/darwin/Av1VideoToolboxDecoder.cpp"],
    hdrs = ["tgcalls/tgcalls/platform/darwin/Av1VideoToolboxDecoder.h"],
    copts = av1_test_copts,
    linkopts = [
        "-framework", "VideoToolbox",
        "-framework", "CoreMedia",
        "-framework", "CoreVideo",
        "-framework", "CoreFoundation",
    ],
    deps = [":tgcalls_core"],
    target_compatible_with = ["@platforms//os:macos"],
)

# The debug playout recording (TG_CALL_PLAYOUT_WAV=1, AudioDeviceIOS): its ring buffer and WAV writer.
cc_test(
    name = "call_playout_recorder_test",
    srcs = [
        "tgcalls/tgcalls/platform/darwin/iOS/CallPlayoutRecorder.cpp",
        "tgcalls/tgcalls/platform/darwin/iOS/CallPlayoutRecorder.h",
        "tgcalls/tgcalls/platform/darwin/iOS/CallPlayoutRecorderTest.cpp",
    ],
    copts = ["-std=c++20"],
)

# H.265 on WebRTC as the iOS app sends and receives it (VideoToolbox, h265_nalu_rewriter, WebRTC's RTP path and
# H26xPacketBuffer), on the Mac: no H.265 coder exists in the CLI's fake platform.
cc_test(
    name = "h265_round_trip_test",
    srcs = [
        "tgcalls/tgcalls/platform/darwin/H265RoundTripTest.cpp",
        "tgcalls/tgcalls/platform/darwin/h265_nalu_rewriter.cc",
        "tgcalls/tgcalls/platform/darwin/h265_nalu_rewriter.h",
    ],
    copts = av1_test_copts + ["-DRTC_ENABLE_H265"],
    linkopts = [
        "-framework", "VideoToolbox",
        "-framework", "CoreMedia",
        "-framework", "CoreVideo",
        "-framework", "CoreFoundation",
        "-framework", "Security",
    ],
    deps = [":tgcalls_core"],
    target_compatible_with = ["@platforms//os:macos"],
)

cc_test(
    name = "av1_videotoolbox_decoder_test",
    srcs = ["tgcalls/tgcalls/av1/Av1VideoToolboxDecoderTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [
        ":av1_videotoolbox_decoder",
        ":tgcalls_core",
    ],
    target_compatible_with = ["@platforms//os:macos"],
)

cc_test(
    name = "av1_encoder_fallback_test",
    srcs = ["tgcalls/tgcalls/av1/Av1EncoderFallbackTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "av1_platform_factories_test",
    srcs = ["tgcalls/tgcalls/av1/Av1PlatformFactoriesTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_reference_audio_sink_test",
    srcs = ["tgcalls/tgcalls/group/GroupReferenceAudioSinkTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_reference_levels_test",
    srcs = ["tgcalls/tgcalls/group/GroupReferenceLevelsTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_reference_field_trials_test",
    srcs = ["tgcalls/tgcalls/group/GroupReferenceFieldTrialsTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_opus_dred_test",
    srcs = [
        "tgcalls/tgcalls/group/GroupOpusDredTest.cpp",
        "//third-party/webrtc:tests/OpusDredTestSignal.h",
    ],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    # libopus's weights blob, which the group engines take as GroupInstanceDescriptor::opusDnnWeights.
    data = ["//third-party/opus:opus_dnn_weights"],
    env = {"OPUS_DNN_WEIGHTS": "$(rootpath //third-party/opus:opus_dnn_weights)"},
    deps = [":tgcalls_core"],
)

# The same test against GroupOpusDred.cpp compiled without TGCALLS_ENABLE_OPUS_DRED, as Telegram-Mac's Package.swift
# and tdesktop (whose WebRTC has no DRED) compile it: the group engines then never ask for DRED.
cc_test(
    name = "group_opus_dred_unavailable_test",
    srcs = [
        "tgcalls/tgcalls/group/GroupOpusDred.cpp",
        "tgcalls/tgcalls/group/GroupOpusDred.h",
        "tgcalls/tgcalls/group/GroupOpusDredTest.cpp",
        "//third-party/webrtc:tests/OpusDredTestSignal.h",
    ],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    data = ["//third-party/opus:opus_dnn_weights"],
    env = {"OPUS_DNN_WEIGHTS": "$(rootpath //third-party/opus:opus_dnn_weights)"},
    deps = ["//third-party/webrtc"],
)

cc_test(
    name = "group_video_payload_types_test",
    srcs = ["tgcalls/tgcalls/group/GroupVideoPayloadTypesTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "av1_top_stream_encoder_test",
    srcs = ["tgcalls/tgcalls/av1/Av1TopStreamEncoderTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "av1_top_layer_factory_test",
    srcs = ["tgcalls/tgcalls/av1/Av1TopLayerFactoryTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_av1_decision_test",
    srcs = ["tgcalls/tgcalls/group/GroupAv1DecisionTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "video_frame_timing_stats_test",
    srcs = ["tgcalls/tgcalls/group/VideoFrameTimingStatsTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "steady_video_jitter_timing_test",
    srcs = ["tgcalls/tgcalls/group/SteadyVideoJitterTimingTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

cc_test(
    name = "av1_send_codec_test",
    srcs = ["tgcalls/tgcalls/av1/Av1SendCodecTest.cpp"],
    copts = av1_test_copts,
    linkopts = av1_test_linkopts,
    deps = [":tgcalls_core"],
)

# The rotation the iOS camera capturer tags its frames with (platform/darwin/CameraFrameRotation.h, header-only and
# UIKit-free). The test sits in tgcalls/Tests: the objc_library compiles every source under platform/darwin.
cc_test(
    name = "camera_frame_rotation_test",
    srcs = [
        "tgcalls/Tests/CameraFrameRotationTest.cpp",
        "tgcalls/tgcalls/platform/darwin/CameraFrameRotation.h",
    ],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-std=c++17",
    ],
)

cc_test(
    name = "content_negotiation_test",
    srcs = ["tgcalls/tgcalls/v2/ContentNegotiationTest.cpp"],
    # Tests v2/ContentNegotiation.cpp, a custom-engine source.
    tags = [] if TGCALLS_CUSTOM_P2P_ENGINE else ["manual"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "channel_manager_test",
    srcs = ["tgcalls/tgcalls/ChannelManagerTest.cpp"],
    # Tests ChannelManager.cpp, shared by the custom engines.
    tags = [] if TGCALLS_CUSTOM_GROUP_ENGINE or TGCALLS_CUSTOM_P2P_ENGINE else ["manual"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "turn_customizer_test",
    srcs = ["tgcalls/tgcalls/TurnCustomizerTest.cpp"],
    # Tests TurnCustomizerImpl.cpp, the custom 1:1 engine's STUN marking (NativeNetworkingImpl).
    tags = [] if TGCALLS_CUSTOM_P2P_ENGINE else ["manual"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "sctp_data_channel_provider_test",
    srcs = ["tgcalls/tgcalls/SctpDataChannelProviderTest.cpp"],
    # Tests SctpDataChannelProviderInterfaceImpl.cpp, shared by the custom engines.
    tags = [] if TGCALLS_CUSTOM_GROUP_ENGINE or TGCALLS_CUSTOM_P2P_ENGINE else ["manual"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

# DcSctpTransport's registrations on its DTLS transport against what ~SctpDataChannelProviderInterfaceImpl removes:
# fails when a WebRTC bump adds one (the provider must then remove it, see sctp_data_channel_provider_test).
sh_test(
    name = "dcsctp_registrations_test",
    srcs = ["tests/dcsctp_registrations_test.sh"],
    args = [
        "$(rootpath //third-party/webrtc:webrtc/media/sctp/dcsctp_transport.cc)",
        "$(rootpath tgcalls/tgcalls/SctpDataChannelProviderInterfaceImpl.cpp)",
    ],
    data = [
        "//third-party/webrtc:webrtc/media/sctp/dcsctp_transport.cc",
        "tgcalls/tgcalls/SctpDataChannelProviderInterfaceImpl.cpp",
    ],
)

cc_test(
    name = "video_stats_log_test",
    srcs = ["tgcalls/tgcalls/v2/VideoStatsLogTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

# InstanceV2CompatImpl's wire framing per call version (header-only, no WebRTC).
cc_test(
    name = "compat_signaling_framing_test",
    srcs = [
        "tgcalls/tgcalls/v2/CompatSignalingFramingTest.cpp",
        "tgcalls/tgcalls/v2/CompatSignalingFraming.h",
    ],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-std=c++20",
    ],
)

cc_test(
    name = "signaling_sctp_options_test",
    srcs = ["tgcalls/tgcalls/v2/SignalingSctpOptionsTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "signaling_fast_path_test",
    srcs = ["tgcalls/tgcalls/v2/SignalingFastPathTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "screencast_send_parameters_test",
    srcs = ["tgcalls/tgcalls/group/ScreencastSendParametersTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_frame_transformer_test",
    srcs = ["tgcalls/tgcalls/group/GroupFrameTransformerTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "screencast_probing_test",
    srcs = ["tgcalls/tgcalls/group/ScreencastProbingTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

cc_test(
    name = "group_external_audio_test",
    srcs = ["tgcalls/tgcalls/group/GroupExternalAudioTest.cpp"],
    copts = [
        "-I{}/tgcalls/tgcalls".format("submodules/TgVoipWebrtc"),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DNDEBUG",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }),
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm", "-ldl"],
        "//conditions:default": ["-framework", "CoreFoundation", "-framework", "Security"],
    }),
    deps = [":tgcalls_core"],
)

# Pure C++ core library for non-iOS targets (e.g. CLI tools).
# Uses FakeInterface instead of darwin platform files.
cc_library(
    name = "tgcalls_core",
    srcs = glob([
        "tgcalls/tgcalls/**/*.h",
        "tgcalls/tgcalls/**/*.hpp",
        "tgcalls/tgcalls/platform/fake/**/*.cpp",
        "tgcalls/tgcalls/third-party/**/*.cpp",
        "tgcalls/tgcalls/utils/**/*.cpp",
    ], allow_empty=True, exclude = [
        "tgcalls/tgcalls/legacy/**",
        "tgcalls/tgcalls/platform/tdesktop/**",
        "tgcalls/tgcalls/platform/android/**",
        "tgcalls/tgcalls/platform/windows/**",
        "tgcalls/tgcalls/platform/uwp/**",
        "tgcalls/tgcalls/platform/darwin/**",
        "tgcalls/tgcalls/desktop_capturer/**",
    ]) + [
        "tgcalls/tgcalls/AudioDeviceHelper.cpp",
        "tgcalls/tgcalls/CodecSelectHelper.cpp",
        "tgcalls/tgcalls/CryptoHelper.cpp",
        "tgcalls/tgcalls/EncryptedConnection.cpp",
        "tgcalls/tgcalls/FakeAudioDeviceModule.cpp",
        "tgcalls/tgcalls/FakeVideoTrackSource.cpp",
        "tgcalls/tgcalls/FieldTrialsConfig.cpp",
        "tgcalls/tgcalls/Instance.cpp",
        "tgcalls/tgcalls/LogSinkImpl.cpp",
        "tgcalls/tgcalls/Message.cpp",
        "tgcalls/tgcalls/StaticThreads.cpp",
        "tgcalls/tgcalls/ThreadLocalObject.cpp",
        "tgcalls/tgcalls/TurnCustomizerImpl.cpp",
        "tgcalls/tgcalls/VideoCaptureInterface.cpp",
        "tgcalls/tgcalls/VideoCaptureInterfaceImpl.cpp",
        # tgcalls' simulcast adapter is plain C++: the fake platform's group screen share uses it as Darwin does.
        "tgcalls/tgcalls/platform/darwin/CustomSimulcastEncoderAdapter.cpp",
        "tgcalls/tgcalls/platform/darwin/CustomSimulcastEncoderAdapter.h",

        "tgcalls/tgcalls/group/GroupAv1Decision.cpp",
        "tgcalls/tgcalls/group/GroupAudioCapturePostProcessor.cpp",
        "tgcalls/tgcalls/group/GroupExternalAudio.cpp",
        "tgcalls/tgcalls/group/GroupFrameTransformer.cpp",
        "tgcalls/tgcalls/group/GroupInstanceReferenceImpl.cpp",
        "tgcalls/tgcalls/group/GroupJoinPayloadInternal.cpp",
        "tgcalls/tgcalls/group/GroupOpusDred.cpp",
        "tgcalls/tgcalls/group/GroupReferenceFieldTrials.cpp",
        "tgcalls/tgcalls/group/GroupVideoPayloadTypes.cpp",
        "tgcalls/tgcalls/group/ScreencastSendParameters.cpp",

        "tgcalls/tgcalls/v2/ExternalSignalingConnection.cpp",
        "tgcalls/tgcalls/v2/InstanceNetworking.cpp",
        "tgcalls/tgcalls/v2/InstanceV2CompatImpl.cpp",
        "tgcalls/tgcalls/v2/InstanceV2ReferenceImpl.cpp",
        "tgcalls/tgcalls/v2/MtProtoDtlsTransport.cpp",
        "tgcalls/tgcalls/v2/VideoStatsLog.cpp",
        "tgcalls/tgcalls/v2wasm/ReferenceCallCore.cpp",
        "tgcalls/tgcalls/v2wasm/SignalingFraming.cpp",
        "tgcalls/tgcalls/v2wasm/CoreGzip.cpp",
        "tgcalls/tgcalls/v2wasm/CallCoreHost.cpp",
        "tgcalls/tgcalls/v2wasm/HostCompressionService.cpp",
        "tgcalls/tgcalls/v2wasm/InstanceV2PumpImpl.cpp",
        "tgcalls/tgcalls/v2wasm/NativeCoreBackend.cpp",
        "tgcalls/tgcalls/v2wasm/WamrCoreBackend.cpp",
        ":reference_core_embedded_src",
        "tgcalls/tgcalls/v2/RawTcpSocket.cpp",
        "tgcalls/tgcalls/v2/ReflectorPort.cpp",
        "tgcalls/tgcalls/v2/ReflectorRelayPortFactory.cpp",
        "tgcalls/tgcalls/v2/Signaling.cpp",
        "tgcalls/tgcalls/v2/SignalingConnection.cpp",
        "tgcalls/tgcalls/v2/SignalingEncryption.cpp",
        "tgcalls/tgcalls/v2/SignalingSctpConnection.cpp",
        "tgcalls/tgcalls/v2/SignalingTranslator.cpp",
    "tgcalls/tgcalls/v2/CustomDcSctpSocket.cpp",
    ] + av1_sources + tgcalls_custom_engine_sources,
    copts = [
        "-I{}/tgcalls/tgcalls".format(package_name()),
        "-Ithird-party/webrtc/webrtc",
        "-Ithird-party/webrtc/dependencies",
        "-Ithird-party/webrtc/absl",
        "-Ithird-party/libyuv",
        "-DRTC_ENABLE_VP9",
        "-DTGVOIP_NAMESPACE=tgvoip_webrtc",
        # CLI/dev only: enables --wasm-core PATH. NEVER add this to the
        # objc_library — the key it unlocks comes from the server, so in a
        # shipped build it would be a remote-code-execution surface. See the
        # security note in v2wasm/CallCoreHost.cpp.
        "-DTGCALLS_ALLOW_EXTERNAL_WASM_CORE=1",
        # CLI/dev only: lets a custom parameter re-enable behaviour the engines
        # deliberately removed (network_reference_immediate_capture_renegotiation),
        # so the harness can reproduce field failures. NEVER add this to the
        # objc_library: customParameters come from the server.
        "-DTGCALLS_ALLOW_TEST_KNOBS=1",
        "-DTGCALLS_ENABLE_AV1=1",
        "-DTGCALLS_ENABLE_OPUS_DRED=1",
        "-DTGCALLS_ENABLE_STEADY_VIDEO_TIMING=1",
        "-std=c++20",
        "-w",
    ] + select({
        "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
        "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
    }) + optimization_flags,
    deps = [
        "//third-party/webrtc",
        "//third-party/boringssl:crypto",
        "//third-party/boringssl:ssl",
        "//third-party/rnnoise:rnnoise",
        "//third-party/libyuv",
        "//third-party/wamr:wamr",
        "//third-party/svt-av1:svt_av1",
    ] + select({
        ":is_macos": ["//third-party/webrtc:webrtc_platform_helpers"],
        "//conditions:default": [],
    }),
    defines = tgcalls_custom_engine_defines,
    linkopts = ["-lz"],
    visibility = [
        "//visibility:public",
    ],
)

broadcast_audio_copts = [
    "-I{}/BroadcastAudio".format(package_name()),
    # As the objc_library sees it (`includes = ["PublicHeaders"]`): <TgVoipWebrtc/BroadcastAudioCoreC.h>.
    "-I{}/PublicHeaders".format(package_name()),
    "-Ithird-party/webrtc/webrtc",
    "-Ithird-party/webrtc/dependencies",
    "-Ithird-party/webrtc/absl",
    "-DNDEBUG",
    "-std=c++20",
    "-w",
] + select({
    "@platforms//os:linux": ["-DWEBRTC_LINUX", "-DWEBRTC_POSIX"],
    "//conditions:default": ["-DWEBRTC_MAC", "-DWEBRTC_POSIX"],
})

# The broadcast audio core for the host: its tests and the testbench runner (broadcast Plan 5).
cc_library(
    name = "broadcast_audio_core",
    srcs = broadcast_audio_sources,
    hdrs = glob(["BroadcastAudio/*.h"]) + ["PublicHeaders/TgVoipWebrtc/BroadcastAudioCoreC.h"],
    copts = broadcast_audio_copts,
    deps = [
        "//third-party/webrtc",
    ] + select({
        ":is_macos": ["//third-party/webrtc:webrtc_platform_helpers"],
        "//conditions:default": [],
    }),
    visibility = [
        "//visibility:public",
    ],
)

cc_test(
    name = "broadcast_audio_core_test",
    srcs = ["BroadcastAudio/Tests/BroadcastAudioCoreTest.cpp"],
    copts = broadcast_audio_copts,
    linkopts = ["-framework", "CoreFoundation", "-framework", "QuartzCore"],
    deps = [":broadcast_audio_core"],
)

cc_library(
    name = "caption_audio_tap",
    srcs = call_captions_sources,
    hdrs = glob(["CallCaptions/*.h"]),
    copts = [
        "-I{}/CallCaptions".format(package_name()),
        "-std=c++20",
    ],
    visibility = [
        "//visibility:public",
    ],
)

cc_test(
    name = "caption_audio_tap_test",
    srcs = ["CallCaptions/Tests/CaptionAudioTapTest.cpp"],
    copts = [
        "-I{}/CallCaptions".format(package_name()),
        "-std=c++20",
    ],
    deps = [":caption_audio_tap"],
)

cc_test(
    name = "broadcast_audio_allocation_test",
    srcs = ["BroadcastAudio/Tests/BroadcastAudioAllocationTest.cpp"],
    copts = broadcast_audio_copts,
    linkopts = ["-framework", "CoreFoundation"],
    deps = [":broadcast_audio_core"],
)

cc_test(
    name = "broadcast_playout_observer_test",
    srcs = ["BroadcastAudio/Tests/BroadcastPlayoutObserverTest.cpp"],
    copts = broadcast_audio_copts + ["-I{}/tgcalls/tgcalls".format(package_name())],
    linkopts = ["-framework", "CoreFoundation", "-framework", "Security"],
    deps = [
        ":broadcast_audio_core",
        ":tgcalls_core",
    ],
)

cc_test(
    name = "shared_audio_device_mixer_test",
    srcs = [
        "Sources/SharedAudioDeviceMixerTest.cpp",
        "Sources/SharedAudioDeviceMixer.cpp",
        "Sources/SharedAudioDeviceMixer.h",
        "Sources/BroadcastAudioChildModule.h",
    ],
    copts = broadcast_audio_copts + [
        "-I{}/Sources".format(package_name()),
        "-I{}/tgcalls/tgcalls".format(package_name()),
    ],
    linkopts = ["-framework", "CoreFoundation", "-framework", "Security"],
    deps = [
        ":broadcast_audio_core",
        ":tgcalls_core",
    ],
)

cc_test(
    name = "broadcast_audio_levels_test",
    srcs = ["BroadcastAudio/Tests/BroadcastAudioLevelsTest.cpp"],
    copts = broadcast_audio_copts,
    linkopts = ["-framework", "CoreFoundation"],
    deps = [":broadcast_audio_core"],
)

broadcast_media_copts = broadcast_audio_copts + ["-I{}/BroadcastMedia".format(package_name())]

broadcast_media_linkopts = select({
    ":is_macos": [
        "-framework", "CoreFoundation",
        "-framework", "CoreMedia",
        "-framework", "CoreVideo",
        "-framework", "VideoToolbox",
    ],
    "//conditions:default": [],
})

# The engine's broadcast decoders as a test-only reference copy (broadcast Plan 8, BroadcastMedia/CLAUDE.md): the
# differential tests decode the same bytes through it and through broadcast_media, and the testbench's part-format test
# (//Tests/BroadcastRunner) reads the emulated server's parts with it.
cc_library(
    name = "broadcast_engine_reference",
    testonly = True,
    srcs = glob(["BroadcastMedia/Tests/EngineReference/*.cpp"]),
    hdrs = glob(["BroadcastMedia/Tests/EngineReference/*.h"]),
    copts = broadcast_media_copts,
    deps = [
        "//submodules/ffmpeg:ffmpeg",
        "//third-party/webrtc",
    ] + select({
        ":is_macos": ["//third-party/webrtc:webrtc_platform_helpers"],
        "//conditions:default": [],
    }),
    visibility = [
        "//visibility:public",
    ],
)

# Broadcast part parsing and decoding for the host: its tests and the testbench runner (broadcast Plan 5). Not for Linux.
cc_library(
    name = "broadcast_media",
    srcs = broadcast_media_sources,
    hdrs = glob(["BroadcastMedia/*.h"]) + ["PublicHeaders/TgVoipWebrtc/BroadcastMediaC.h"],
    copts = broadcast_media_copts,
    linkopts = broadcast_media_linkopts,
    deps = [
        ":broadcast_audio_core",
        "//submodules/ffmpeg:ffmpeg",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The C APIs as Swift modules for host Swift (the broadcast runner, Tests/BroadcastRunner): only the C headers, since the
# libraries' other headers are C++.
swift_interop_hint(
    name = "broadcast_audio_core_c_swift",
    module_name = "BroadcastAudioCoreC",
)

cc_library(
    name = "broadcast_audio_core_c",
    hdrs = ["PublicHeaders/TgVoipWebrtc/BroadcastAudioCoreC.h"],
    includes = ["PublicHeaders"],
    aspect_hints = [":broadcast_audio_core_c_swift"],
    deps = [":broadcast_audio_core"],
    visibility = ["//visibility:public"],
)

swift_interop_hint(
    name = "broadcast_media_c_swift",
    module_name = "BroadcastMediaC",
)

cc_library(
    name = "broadcast_media_c",
    hdrs = ["PublicHeaders/TgVoipWebrtc/BroadcastMediaC.h"],
    includes = ["PublicHeaders"],
    aspect_hints = [":broadcast_media_c_swift"],
    deps = [
        ":broadcast_audio_core_c",
        ":broadcast_media",
    ],
    visibility = ["//visibility:public"],
)

cc_test(
    name = "broadcast_part_header_test",
    srcs = [
        "BroadcastMedia/Tests/BroadcastPartHeaderTest.cpp",
        "BroadcastMedia/Tests/BroadcastPartTestWriter.h",
    ],
    copts = broadcast_media_copts + ["-I{}/BroadcastMedia/Tests".format(package_name())],
    deps = [":broadcast_media"],
)

# Differential: the engine's own classes (tgcalls_core) decode the same parts as the reference.
cc_test(
    name = "broadcast_listener_audio_test",
    srcs = [
        "BroadcastMedia/Tests/BroadcastListenerAudioTest.cpp",
        "BroadcastMedia/Tests/OggOpusTestWriter.h",
    ],
    copts = broadcast_media_copts + [
        "-I{}/BroadcastMedia/Tests".format(package_name()),
    ],
    linkopts = ["-framework", "Security"],
    deps = [
        ":broadcast_engine_reference",
        ":broadcast_media",
        "//third-party/opus",
    ],
)

# Differential like the audio test; the fixtures are made by BroadcastMedia/Tests/fixtures/make-video-fixtures.sh.
cc_test(
    name = "broadcast_video_decoder_test",
    srcs = [
        "BroadcastMedia/Tests/BroadcastVideoDecoderTest.cpp",
        "BroadcastMedia/Tests/BroadcastPartTestWriter.h",
    ],
    data = glob(["BroadcastMedia/Tests/fixtures/*.mp4"]),
    copts = broadcast_media_copts + [
        "-I{}/BroadcastMedia/Tests".format(package_name()),
    ],
    linkopts = ["-framework", "Security"],
    deps = [
        ":broadcast_engine_reference",
        ":broadcast_media",
    ],
)

# A broadcast decoder fixture the app-side player's tests decode too (TelegramVoipTests).
exports_files(["BroadcastMedia/Tests/fixtures/h264.mp4"])
