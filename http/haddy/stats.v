module haddy

import sync
import time

// ListenStats is the per-listener part of the admin statistics.
pub struct ListenStats {
pub:
	requests          u64
	bytes_sent        u64
	duration_total_ms i64
	duration_avg_ms   f64
	duration_max_ms   i64
}

// StatsSnapshot is the immutable view returned by GET /adm/status.
pub struct StatsSnapshot {
pub:
	uptime_seconds     i64
	requests_total     u64
	requests_in_flight i64
	bytes_sent         u64
	status_2xx         u64
	status_3xx         u64
	status_4xx         u64
	status_5xx         u64
	duration_total_ms  i64
	duration_avg_ms    f64
	duration_max_ms    i64
	per_listen         map[string]ListenStats
}

// Stats collects request counts and handler durations for every listener.
// Admin requests use the same counters; the prefix they arrived on decides the
// per_listen bucket.
pub struct Stats {
mut:
	mu                 &sync.Mutex = unsafe { nil }
	started            time.Time
	requests_total     u64
	requests_in_flight i64
	bytes_sent         u64
	status_2xx         u64
	status_3xx         u64
	status_4xx         u64
	status_5xx         u64
	duration_total_ms  i64
	duration_max_ms    i64
	per_listen         map[string]ListenStats
}

pub fn new_stats() &Stats {
	return &Stats{
		mu:         sync.new_mutex()
		started:    time.now()
		per_listen: map[string]ListenStats{}
	}
}

pub fn (s &Stats) begin() {
	s.mu.lock()
	s.requests_in_flight++
	s.mu.unlock()
}

pub fn (s &Stats) record(listen string, status int, bytes int, elapsed time.Duration) {
	s.mu.lock()
	s.requests_in_flight--
	s.requests_total++
	s.bytes_sent += u64(bytes)
	ms := elapsed.milliseconds()
	s.duration_total_ms += ms
	if ms > s.duration_max_ms {
		s.duration_max_ms = ms
	}
	if status >= 200 && status < 300 {
		s.status_2xx++
	} else if status >= 300 && status < 400 {
		s.status_3xx++
	} else if status >= 400 && status < 500 {
		s.status_4xx++
	} else if status >= 500 {
		s.status_5xx++
	}
	mut ls := s.per_listen[listen] or { ListenStats{} }
	ls.requests++
	ls.bytes_sent += u64(bytes)
	ls.duration_total_ms += ms
	if ms > ls.duration_max_ms {
		ls.duration_max_ms = ms
	}
	ls.duration_avg_ms = f64(ls.duration_total_ms) / f64(ls.requests)
	s.per_listen[listen] = ls
	s.mu.unlock()
}

pub fn (s &Stats) snapshot() StatsSnapshot {
	s.mu.lock()
	avg := if s.requests_total > 0 {
		f64(s.duration_total_ms) / f64(s.requests_total)
	} else {
		0.0
	}
	snapshot := StatsSnapshot{
		uptime_seconds:     i64(time.since(s.started).seconds())
		requests_total:     s.requests_total
		requests_in_flight: s.requests_in_flight
		bytes_sent:         s.bytes_sent
		status_2xx:         s.status_2xx
		status_3xx:         s.status_3xx
		status_4xx:         s.status_4xx
		status_5xx:         s.status_5xx
		duration_total_ms:  s.duration_total_ms
		duration_avg_ms:    avg
		duration_max_ms:    s.duration_max_ms
		per_listen:         s.per_listen.clone()
	}
	s.mu.unlock()
	return snapshot
}

// reset clears counters and per-listener stats. Uptime and in-flight requests
// are preserved; requests that finish after the reset are counted again.
pub fn (s &Stats) reset() {
	s.mu.lock()
	s.requests_total = 0
	s.bytes_sent = 0
	s.status_2xx = 0
	s.status_3xx = 0
	s.status_4xx = 0
	s.status_5xx = 0
	s.duration_total_ms = 0
	s.duration_max_ms = 0
	s.per_listen = map[string]ListenStats{}
	s.mu.unlock()
}
