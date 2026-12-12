//
//  JellyfinDeviceProfile.swift
//  JellyBoi
//
//  Step 2: Stream Resolution (Device Capabilities)
//  Advertises AetherEngine playback capabilities to Jellyfin so the server
//  can hand over the original file instead of transcoding it.
//

import JellyfinAPI

/// Device profiles advertised to Jellyfin when negotiating playback (Step 2: Stream Resolution).
///
/// `aether` describes what AetherEngine can open directly, which is effectively every
/// container and codec the app is likely to encounter. FFmpeg demuxes and the engine
/// software-decodes cropped legacy frames, so the server only transcodes for a bitrate cap.
nonisolated enum JellyfinDeviceProfile {

    /// AetherEngine playback: the original file is delivered whenever possible.
    static var aether: DeviceProfile {
        DeviceProfile(
            directPlayProfiles: [
                DirectPlayProfile(
                    audioCodec: "aac,mp3,ac3,eac3,dts,truehd,flac,alac,opus,vorbis,mp2,pcm_s16le,pcm_s24le,wav,wma",
                    container: "mkv,mp4,m4v,mov,avi,ts,m2ts,mpegts,webm,flv,wmv,mpg,mpeg,vob,ogm,ogv,3gp",
                    type: .video,
                    videoCodec: "h264,hevc,av1,vp9,vp8,mpeg2video,mpeg4,vc1,msmpeg4v3,prores,theora,wmv3"
                ),
                DirectPlayProfile(
                    audioCodec: "aac,mp3,flac,alac,opus,vorbis,wav,pcm",
                    container: "mp3,m4a,aac,flac,wav,ogg,opus",
                    type: .audio
                )
            ],
            maxStaticBitrate: 500_000_000,
            maxStreamingBitrate: 500_000_000,
            name: "JellyBoi (AetherEngine)",
            subtitleProfiles: [
                SubtitleProfile(format: "vtt", method: .embed),
                SubtitleProfile(format: "webvtt", method: .embed),
                SubtitleProfile(format: "subrip", method: .embed),
                SubtitleProfile(format: "srt", method: .embed),
                SubtitleProfile(format: "ass", method: .embed),
                SubtitleProfile(format: "ssa", method: .embed),
                SubtitleProfile(format: "pgs", method: .embed),
                SubtitleProfile(format: "pgssub", method: .embed),
                SubtitleProfile(format: "dvdsub", method: .embed),
                SubtitleProfile(format: "dvd_subtitle", method: .embed),
                SubtitleProfile(format: "dvbsub", method: .embed),
                SubtitleProfile(format: "mov_text", method: .embed),
                SubtitleProfile(format: "ttml", method: .embed),
                SubtitleProfile(format: "sub", method: .embed)
            ],
            transcodingProfiles: [
                TranscodingProfile(
                    protocol: .hls,
                    audioCodec: "aac,mp3,ac3,eac3",
                    container: "mp4",
                    context: .streaming,
                    enableAudioVbrEncoding: true,
                    enableMpegtsM2TsMode: false,
                    enableSubtitlesInManifest: true,
                    isBreakOnNonKeyFrames: true,
                    isCopyTimestamps: true,
                    isEstimateContentLength: false,
                    maxAudioChannels: "6",
                    minSegments: 1,
                    segmentLength: 6,
                    transcodeSeekInfo: .auto,
                    type: .video,
                    videoCodec: "h264,hevc"
                ),
                TranscodingProfile(
                    protocol: .hls,
                    audioCodec: "aac,mp3,ac3,eac3",
                    container: "ts",
                    context: .streaming,
                    enableAudioVbrEncoding: true,
                    enableMpegtsM2TsMode: false,
                    enableSubtitlesInManifest: true,
                    isBreakOnNonKeyFrames: true,
                    isCopyTimestamps: true,
                    isEstimateContentLength: false,
                    maxAudioChannels: "6",
                    minSegments: 1,
                    segmentLength: 6,
                    transcodeSeekInfo: .auto,
                    type: .video,
                    videoCodec: "h264"
                ),
                TranscodingProfile(
                    protocol: .hls,
                    audioCodec: "aac,mp3",
                    container: "mp4",
                    context: .streaming,
                    enableAudioVbrEncoding: true,
                    enableMpegtsM2TsMode: false,
                    enableSubtitlesInManifest: true,
                    isBreakOnNonKeyFrames: true,
                    isCopyTimestamps: true,
                    isEstimateContentLength: false,
                    maxAudioChannels: "6",
                    minSegments: 1,
                    segmentLength: 6,
                    transcodeSeekInfo: .auto,
                    type: .audio
                )
            ]
        )
    }
}
