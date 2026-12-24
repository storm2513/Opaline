import AVKit
import UIKit

// MARK: - Player Observing

extension WatchViewController {
    func startObservingPlayerItem(_ item: AVPlayerItem) {
        errorLogReader = PlayerErrorLogReader(item: item)
        statusObservation = item.observe(
            \.status,
            options: [.initial, .new]
        ) { [weak self] observed, _ in
            self?.handlePlayerItemStatusChange(observed)
        }
        addPlayerNotificationObservers(for: item)
    }

    func addPlayerNotificationObservers(
        for item: AVPlayerItem
    ) {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(playerItemDidFailToPlayToEnd(_:)),
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: item
        )
        nc.addObserver(
            self,
            selector: #selector(playerItemNewErrorLogEntry(_:)),
            name: .AVPlayerItemNewErrorLogEntry,
            object: item
        )
        nc.addObserver(
            self,
            selector: #selector(playerItemDidPlayToEnd(_:)),
            name: .AVPlayerItemDidPlayToEndTime,
            object: item
        )
    }

    func stopObservingPlayerItem(
        _ item: AVPlayerItem
    ) {
        let nc = NotificationCenter.default
        nc.removeObserver(
            self,
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: item
        )
        nc.removeObserver(
            self,
            name: .AVPlayerItemNewErrorLogEntry,
            object: item
        )
        nc.removeObserver(
            self,
            name: .AVPlayerItemDidPlayToEndTime,
            object: item
        )
        errorLogReader = nil
        statusObservation?.invalidate()
        statusObservation = nil
    }

    func handlePlayerItemStatusChange(
        _ item: AVPlayerItem
    ) {
        switch item.status {
        case .readyToPlay:
            didVideoBecomeReady = true
            logReadyToPlay(item)
        case .failed:
            logPlaybackFailure(item)
        case .unknown:
            AppLog.player("player item status unknown")
        @unknown default:
            AppLog.player(
                "player item status unexpected"
            )
        }
    }

    func logReadyToPlay(_ item: AVPlayerItem) {
        if applyRecoverySeekIfNeeded(item) {
            // The rebuilt player needs its lock-screen controls back: the
            // attach ended the old Now Playing session.
            beginNowPlayingSession(duration: CMTimeGetSeconds(item.duration))
            return
        }
        // Not an early return: a switched stream still needs its Now Playing
        // session rebound to the new player below.
        applyResumeSeekIfNeeded()
        let duration = CMTimeGetSeconds(item.duration)
        let tracks = item.tracks
            .map {
                $0.assetTrack?.mediaType.rawValue
                    ?? "?"
            }
            .joined(separator: ",")
        AppLog.player(
            "player item ready:"
                + " duration=\(duration)s"
                + " tracks=[\(tracks)]"
        )
        seekToSavedPositionIfNeeded()
        beginNowPlayingSession(duration: duration)
    }

    private func seekToSavedPositionIfNeeded() {
        guard !didSeekToSavedPosition else {
            return
        }
        didSeekToSavedPosition = true
        guard let player = videoPlayerView?.player else {
            return
        }
        let dur = CMTimeGetSeconds(
            player.currentItem?.duration ?? .zero
        )
        guard let saved = WatchProgressStore.shared.resumeSeconds(
            forVideoId: initialVideo.id, duration: dur
        ) else {
            return
        }
        // A segment submitted since the last watch can cover the saved
        // position: land after it rather than in it.
        let pos = sponsorBlock.resumeTarget(for: saved)
        sponsorBlock.rearm()
        // The source may already have built the stream at this position
        // (SABR opens at the playhead) — seeking to where playback already
        // stands is a no-op, so this stays unconditional.
        seekCoveringStart(player, to: pos)
        AppLog.player(
            "resumed at \(Int(pos))s of \(Int(dur))s"
                + (pos == saved ? "" : " (saved \(Int(saved))s is in a skipped segment)")
        )
    }

    /// Until the seek lands the item shows its opening frame and clock; keep
    /// both covered so the video appears straight at the resume point.
    private func seekCoveringStart(_ player: AVPlayer, to pos: Double) {
        // Not while the app is inactive or in PiP: a hidden layer can keep
        // PiP from starting, and nothing on screen needs covering then.
        let onScreen = UIApplication.shared.applicationState == .active
            && videoPlayerView?.isPiPActive == false
        let cover = onScreen && abs(CMTimeGetSeconds(player.currentTime()) - pos) > 1
        let item = player.currentItem
        if cover {
            videoPlayerView?.beginResumeSeek(to: pos)
        }
        player.seek(
            to: CMTime(seconds: pos, preferredTimescale: 1_000),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            guard cover else {
                return
            }
            DispatchQueue.main.async {
                // A late completion from a replaced item must not lift the
                // cover of the one after it.
                guard let view = self?.videoPlayerView, view.player?.currentItem === item else {
                    return
                }
                view.endResumeSeek()
            }
        }
    }

    func logPlaybackFailure(_ item: AVPlayerItem) {
        let nsError = item.error as NSError?
        let desc = item.error?.localizedDescription
            ?? "unknown"
        let domain = nsError?.domain ?? "nil"
        let code = nsError?.code ?? 0
        AppLog.player(
            "player item FAILED: \(desc)"
                + " domain=\(domain)"
                + " code=\(code)"
        )
        logUnderlyingError(nsError)
        if recoverIfOwnItemFailed(item) {
            return
        }
        // Whatever the domain, a failed item never plays again.
        hasSeenPlaybackError = true
        if !isRecoveringPlayback {
            AppLog.player(
                "player failure — scheduling recovery"
            )
            recoverPlayback()
        }
    }

    func logUnderlyingError(_ nsError: NSError?) {
        guard let underlying = nsError?
            .userInfo[NSUnderlyingErrorKey]
            as? NSError
        else {
            return
        }
        AppLog.player(
            "underlying error:"
                + " \(underlying.domain)"
                + " code=\(underlying.code)"
                + " \(underlying.localizedDescription)"
        )
    }

    @objc
    func playerItemDidFailToPlayToEnd(
        _ note: Notification
    ) {
        // AVFoundation may post this off the main thread.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.playerItemDidFailToPlayToEnd(note)
            }
            return
        }
        let errorKey =
            AVPlayerItemFailedToPlayToEndTimeErrorKey
        let error =
            (note.userInfo?[errorKey] as? Error)?
                .localizedDescription ?? "unknown"
        AppLog.player(
            "player item failed to end: \(error)"
        )
        let item = note.object as? AVPlayerItem
        // A failure of an item already replaced is not this one's.
        guard item === videoPlayerView?.player?.currentItem else {
            return
        }
        if recoverIfOwnItemFailed(item) {
            return
        }
        hasSeenPlaybackError = true
        if !isRecoveringPlayback {
            recoverPlayback()
        }
    }

    @objc
    func playerItemNewErrorLogEntry(
        _ note: Notification
    ) {
        // AVFoundation may post this off the main thread.
        DispatchQueue.main.async { [weak self] in
            guard let reader = self?.errorLogReader,
                  reader.item === note.object as? AVPlayerItem else {
                return
            }
            self?.handleNewErrors(from: reader)
        }
    }

    private func handleNewErrors(from reader: PlayerErrorLogReader) {
        reader.readNewEvents { [weak self] events in
            // By now another item may be playing, and this is not its error.
            guard let self, self.errorLogReader === reader else {
                return
            }
            events.forEach { self.handleErrorLogEntry($0, of: reader.item) }
        }
    }

    private func handleErrorLogEntry(_ last: AVPlayerItemErrorLogEvent, of item: AVPlayerItem) {
        let domain = last.errorDomain
        let comment = last.errorComment ?? "nil"
        let uri = last.uri ?? "nil"
        AppLog.player(
            "player error log: domain=\(domain), code=\(last.errorStatusCode),"
                + " comment=\(comment), uri=\(uri)"
        )
        if last.errorStatusCode == 403, item === videoPlayerView?.player?.currentItem {
            // AVPlayer retries by itself. Only when that does not help is a
            // rebuilt stream, or the last one, over.
            if playbackFacade.isRecoverySpent
                || (playbackFacade.recoveryAttempts > 0 && item.status != .readyToPlay) {
                showPlaybackErrorOnceStalled("player.error.playback".localized)
                return
            }
            hasSeenPlaybackError = true
            if !isRecoveringPlayback {
                AppLog.player(
                    "403 detected — scheduling recovery"
                )
                recoverPlayback()
            }
        }
    }
}
