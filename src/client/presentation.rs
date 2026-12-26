use std::time::{Duration, Instant};

#[derive(Default)]
pub(super) struct Presentation {
    last: Option<Instant>,
}

impl Presentation {
    const MAX_BACKLOG_INTERVAL: Duration = Duration::from_millis(16);

    pub(super) fn should_render(&mut self, queued: bool, pending: usize, now: Instant) -> bool {
        // When newer frames are already waiting in the decode queue, skip UI
        // upload of stale intermediate frames while still decoding references.
        // Keep a 16ms (~60fps) upper bound so continuous backlog never stalls.
        if queued
            && pending >= 1
            && self
                .last
                .is_some_and(|last| now.duration_since(last) < Self::MAX_BACKLOG_INTERVAL)
        {
            return false;
        }
        self.last = Some(now);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_keyframes_and_latest_tail_frame() {
        let mut gate = Presentation::default();
        let now = Instant::now();
        assert!(gate.should_render(true, 6, now));
        assert!(!gate.should_render(true, 5, now));
        assert!(!gate.should_render(true, 1, now));
        assert!(gate.should_render(false, 4, now));
        assert!(gate.should_render(true, 0, now));
    }

    #[test]
    fn continuous_backlog_maintains_60fps_floor() {
        let mut gate = Presentation::default();
        let now = Instant::now();
        let displayed: Vec<_> = (0..=64)
            .filter(|&ms| gate.should_render(true, 10, now + Duration::from_millis(ms)))
            .collect();
        assert_eq!(displayed, [0, 16, 32, 48, 64]);
    }
}
