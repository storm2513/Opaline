import UIKit

// MARK: - Controls Auto-Hide

extension VideoPlayerView {
    func scheduleAutoHide() {
        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            // Not playing yet is not the same as paused: dropping the hide
            // here left the overlay up for good over a video that started a
            // moment later, e.g. one opened from history at its saved point.
            guard self.player?.rate ?? 0 > 0 else {
                let status = self.player?.timeControlStatus.rawValue ?? -1
                AppLog.player("auto-hide postponed: not playing yet (status \(status))")
                self.hidesControlsOncePlaying = true
                return
            }
            self.setControls(
                visible: false,
                animated: true
            )
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 3,
            execute: item
        )
    }

    /// For flows that keep the controls up on purpose (speed overlay, scrub,
    /// end screen): this also drops a pending hide-on-resume.
    func pauseAutoHide() {
        hideWorkItem?.cancel()
        hidesControlsOncePlaying = false
        multitaskPause.autoHideOnResume = false
    }

    /// The video is rendering: the buffering spinner goes, and a hide that
    /// came due before playback started runs now.
    func didStartPlaying() {
        hideBufferingIndicator()
        if hidesControlsOncePlaying {
            hidesControlsOncePlaying = false
            scheduleAutoHide()
        }
    }
}
