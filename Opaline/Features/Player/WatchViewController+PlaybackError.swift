import UIKit

// MARK: - Telling the user why playback failed

extension WatchViewController {
    /// Playback is over: nothing is left to try. The player view covers the
    /// label, in fullscreen from another window level, so both step aside.
    func showPlaybackError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            (self.isRecoveringPlayback, self.isShowingPlaybackError) = (false, true)
            self.recovery = RecoveryState(isFirstStart: self.recovery.isFirstStart)
            self.exitFullscreenIfNeeded()
            self.setErrorStatus(message)
            self.videoPlayerView?.hideBufferingIndicator()
            self.playerStatusLabel.isHidden = false
            self.playerContainer.bringSubviewToFront(self.playerStatusLabel)
        }
    }

    /// The error belongs on top of a player that stopped, and nowhere once it
    /// plays: AVPlayer can get past an error on its own. Leaving fullscreen
    /// puts the player view back on top, so this runs again after that.
    func raisePlaybackError() {
        // In the background the last video plays on while the next one loads,
        // and the error is the next one's.
        guard isShowingPlaybackError, savedPlayerForBackground == nil else {
            return
        }
        if videoPlayerView?.player?.timeControlStatus == .playing {
            (playerStatusLabel.isHidden, isShowingPlaybackError) = (true, false)
        } else {
            playerContainer.bringSubviewToFront(playerStatusLabel)
        }
    }

    /// A quality or track switch failed; the old item keeps playing.
    func showSwitchError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.setErrorStatus(message)
        }
    }

    private func setErrorStatus(_ message: String) {
        playerSpinner.stopAnimating()
        playerStatusLabel.text = "player.error.withMessage".localized(with: message)
        playerStatusLabel.textColor = .systemRed
    }
}
