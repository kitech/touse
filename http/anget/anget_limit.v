module anget

import sync
import time

// BandwidthLimiter is a shared token bucket for the libcurl backend.
// libcurl only limits a single transfer, so the aggregate limit is enforced
// here: every worker reports its received bytes and sleeps when the shared
// budget for the current second is used up.
pub struct BandwidthLimiter {
mut:
	mu           &sync.Mutex = unsafe { nil }
	limit        i64
	window_start i64
	used         i64
}

pub fn new_bandwidth_limiter(limit i64) &BandwidthLimiter {
	return &BandwidthLimiter{
		mu:    sync.new_mutex()
		limit: limit
	}
}

pub fn (l &BandwidthLimiter) set_limit(limit i64) {
	l.mu.lock()
	l.limit = limit
	l.used = 0
	l.window_start = 0
	l.mu.unlock()
}

pub fn (l &BandwidthLimiter) get_limit() i64 {
	l.mu.lock()
	defer {
		l.mu.unlock()
	}
	return l.limit
}

// consume registers delta bytes and returns how many ms the caller should
// sleep to stay within the configured rate.
pub fn (l &BandwidthLimiter) consume(delta i64) i64 {
	l.mu.lock()
	if l.limit <= 0 || delta <= 0 {
		l.mu.unlock()
		return 0
	}
	now := time.now().unix_milli()
	if l.window_start == 0 || now - l.window_start >= 1000 {
		l.window_start = now
		l.used = 0
	}
	l.used += delta
	mut wait := i64(0)
	if l.used > l.limit {
		wait = 1000 - (now - l.window_start)
		if wait < 10 {
			wait = 10
		}
		l.used = 0
		l.window_start = now + wait
	}
	l.mu.unlock()
	return wait
}
