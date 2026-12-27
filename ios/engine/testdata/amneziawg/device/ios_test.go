// SPDX-License-Identifier: MPL-2.0

package device

import (
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

func TestQueuedExpirationLeavesLaterDeadlineArmed(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var fired []time.Duration
		var timer *Timer
		timer = new(Peer).NewTimer(func(_ *Peer, d time.Duration) {
			fired = append(fired, d)
			if len(fired) == 1 {
				timer.Mod(time.Second)
			}
		})
		defer timer.DelSync()
		timer.Mod(time.Second)
		timer.Mod(3 * time.Second)
		time.Sleep(time.Second)
		// A callback queued by the first interval finally gets runningLock.
		if timer.takeExpired() != 0 || !timer.IsPending() {
			t.Fatal("the queued callback consumed the new interval")
		}
		time.Sleep(2 * time.Second)
		synctest.Wait()
		if len(fired) != 1 || fired[0] != 3*time.Second || !timer.IsPending() {
			t.Fatalf("rearming from callback failed: %v", fired)
		}
		time.Sleep(time.Second)
		synctest.Wait()
		if len(fired) != 2 || fired[1] != time.Second || timer.IsPending() {
			t.Fatalf("unexpected expirations: %v", fired)
		}
	})
}

// Exercise the lock shared by the callback, Mod, Del and IsPending under -race.
func TestConcurrentTimerModification(t *testing.T) {
	timer := new(Peer).NewTimer(func(*Peer, time.Duration) {})
	var workers sync.WaitGroup
	for range 4 {
		workers.Go(func() {
			for range 1000 {
				timer.Mod(time.Nanosecond)
				timer.IsPending()
				timer.Del()
			}
		})
	}
	workers.Wait()
	timer.DelSync()
	if timer.IsPending() {
		t.Fatal("timer still armed after DelSync")
	}
}
