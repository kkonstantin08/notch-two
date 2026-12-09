//
//  NowPlayingController.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import AppKit
import Combine
import Foundation
import OSLog

@MainActor
final class NowPlayingController: NowPlayingRuntimeControlling {
    func updatePlaybackInfo() async {
        await fetchFavoriteStateIfSupported()
    }

    // MARK: - Properties
    @Published private(set) var playbackState: PlaybackState = .init(
        bundleIdentifier: ""
    )

    var playbackStatePublisher: AnyPublisher<PlaybackState, Never> {
        $playbackState.eraseToAnyPublisher()
    }

    var supportsVolumeControl: Bool {
        let bundleID = playbackState.bundleIdentifier
        return bundleID == MediaAppBundleID.appleMusic || bundleID == MediaAppBundleID.spotify
    }

    var supportsFavorite: Bool {
        playbackState.supportsNowPlayingFavorite
    }

    func setFavorite(_ favorite: Bool) async {
        guard supportsFavorite,
              !NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic).isEmpty
        else { return }

        let requestedTrack = playbackState
        let script = """
        tell application "Music"
            set favorited of current track to \(favorite ? "true" : "false")
        end tell
        """
        do {
            try await AppleScriptHelper.executeVoid(script)
        } catch {
            return
        }
        guard playbackState.isSameTrack(as: requestedTrack) else { return }
        await fetchFavoriteStateIfSupported()
    }

    // MARK: - Media Remote Functions
    private let mediaRemoteBundle: CFBundle
    private let MRMediaRemoteSetShuffleModeFunction: @convention(c) (Int) -> Void
    private let MRMediaRemoteSetRepeatModeFunction: @convention(c) (Int) -> Void
    private let adapterScriptURL: URL
    private let adapterFrameworkPath: String

    let runtimeFailures: AsyncStream<Void>
    private let runtimeFailureContinuation: AsyncStream<Void>.Continuation

    private var streamSession: NowPlayingStreamSession?
    private var adapterCommandTask: Task<Void, Never>?
    // MARK: - Initialization
    init() throws {
        let resources = try NowPlayingResources.load()

        guard
            let bundle = CFBundleCreate(
                kCFAllocatorDefault,
                NSURL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework")),
            let MRMediaRemoteSetShuffleModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetShuffleMode" as CFString),
            let MRMediaRemoteSetRepeatModePointer = CFBundleGetFunctionPointerForName(
                bundle, "MRMediaRemoteSetRepeatMode" as CFString)
        else {
            throw NowPlayingError.unavailable
        }

        mediaRemoteBundle = bundle
        MRMediaRemoteSetShuffleModeFunction = unsafeBitCast(
            MRMediaRemoteSetShuffleModePointer, to: (@convention(c) (Int) -> Void).self)
        MRMediaRemoteSetRepeatModeFunction = unsafeBitCast(
            MRMediaRemoteSetRepeatModePointer, to: (@convention(c) (Int) -> Void).self)
        adapterScriptURL = resources.adapterScriptURL
        adapterFrameworkPath = resources.adapterFrameworkPath

        let runtimeFailureChannel = AsyncStream.makeStream(of: Void.self)
        runtimeFailures = runtimeFailureChannel.stream
        runtimeFailureContinuation = runtimeFailureChannel.continuation

    }

    deinit {
        adapterCommandTask?.cancel()
        if let streamSession {
            Task { @MainActor in
                streamSession.stop()
            }
        }
        runtimeFailureContinuation.finish()
    }

    // MARK: - Protocol Implementation
    func play() async {
        await sendAdapterCommand("send", "0")
    }

    func pause() async {
        await sendAdapterCommand("send", "1")
    }

    func togglePlay() async {
        await sendAdapterCommand("send", "2")
    }

    func nextTrack() async {
        await sendAdapterCommand("send", "4")
    }

    func previousTrack() async {
        await sendAdapterCommand("send", "5")
    }

    func seek(to time: Double) async {
        guard time >= 0, let microseconds = Int64(exactly: (time * 1_000_000).rounded()) else { return }
        await sendAdapterCommand("seek", String(microseconds))
    }

    private func sendAdapterCommand(_ arguments: String...) async {
        let command = Task { [weak self, previous = adapterCommandTask] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }

            // Direct MediaRemote calls can report success without reaching Chrome.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = [adapterScriptURL.path, adapterFrameworkPath] + arguments
            do {
                if try await !TimedProcessRunner.exitsSuccessfully(process, timeout: .seconds(2)) {
                    Log.music.error("Now Playing adapter command failed")
                }
            } catch is CancellationError {
                return
            } catch {
                Log.music.error("Could not run Now Playing adapter command: \(error.localizedDescription)")
            }
        }
        adapterCommandTask = command
        await withTaskCancellationHandler {
            await command.value
        } onCancel: {
            command.cancel()
        }
    }

    func isActive() -> Bool {
        return true
    }

    func toggleShuffle() async {
        guard playbackState.supportsNowPlayingPlaybackModes else { return }
        MRMediaRemoteSetShuffleModeFunction(playbackState.isShuffled ? 1 : 3)
        playbackState.isShuffled.toggle()
    }

    func toggleRepeat() async {
        guard playbackState.supportsNowPlayingPlaybackModes else { return }
        let newRepeatMode = (playbackState.repeatMode == .off) ? 3 : (playbackState.repeatMode.rawValue - 1)
        playbackState.repeatMode = RepeatMode(rawValue: newRepeatMode) ?? .off
        MRMediaRemoteSetRepeatModeFunction(newRepeatMode)
    }

    func setVolume(_ level: Double) async {
        // MediaRemote framework doesn't provide direct volume control for the active audio session
        // As a workaround, try to control the currently active music app directly
        let clampedLevel = max(0.0, min(1.0, level))
        let volumePercentage = Int(clampedLevel * 100)

        let bundleID = playbackState.bundleIdentifier
        if !bundleID.isEmpty {
            if bundleID == MediaAppBundleID.appleMusic {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
                if !runningApps.isEmpty {
                    let script = "tell application \"Music\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            } else if bundleID == MediaAppBundleID.spotify {
                let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.spotify)
                if !runningApps.isEmpty {
                    let script = "tell application \"Spotify\" to set sound volume to \(volumePercentage)"
                    try? await AppleScriptHelper.executeVoid(script)
                }
            }
        }

        playbackState.volume = clampedLevel
    }

    // MARK: - Runtime Stream Lifecycle
    func startRuntimeStream() {
        guard streamSession == nil else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = NowPlayingStreamSession.parentBoundArguments(
            script: adapterScriptURL, arguments: [adapterFrameworkPath, "stream"])

        let session = NowPlayingStreamSession(
            process: process,
            onUpdate: { [weak self] update in
                self?.handleAdapterUpdate(update)
            },
            onFailure: { [weak self] in
                guard let self else { return }
                self.streamSession = nil
                self.runtimeFailureContinuation.yield()
            }
        )
        streamSession = session
        session.start()
    }

    func stopRuntimeStream() {
        let session = streamSession
        streamSession = nil
        session?.stop()
    }

    // MARK: - Update Methods
    private func handleAdapterUpdate(_ update: NowPlayingUpdate) {
        playbackState = update.applying(to: playbackState)
    }

    private func fetchFavoriteStateIfSupported() async {
        guard playbackState.bundleIdentifier == MediaAppBundleID.appleMusic else { return }
        let requestedTrack = playbackState

        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: MediaAppBundleID.appleMusic)
        guard !runningApps.isEmpty else { return }

        let script = """
        tell application "Music"
            return favorited of current track
        end tell
        """
        if let result = try? await AppleScriptHelper.execute(script),
           result.descriptorType == typeBoolean,
           playbackState.isSameTrack(as: requestedTrack),
           playbackState.isFavorite != result.booleanValue {
            var updated = playbackState
            updated.isFavorite = result.booleanValue
            playbackState = updated
        }
    }
}
