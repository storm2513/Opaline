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
            // The next video must not inherit a recovery that never landed.
            (self.isRecoveringPlayback, self.pendingRecoverySeek) = (false, false)
            self.recovery = RecoveryState()
            self.exitFullscreenIfNeeded()
            self.setErrorStatus(message)
            self.videoPlayerView?.hideBufferingIndicator()
            self.playerStatusLabel.isHidden = false
            self.playerContainer.bringSubviewToFront(self.playerStatusLabel)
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
