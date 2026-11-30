import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;

// Connect IQ allows an app only a few system timers at once ("Too Many
// Timers" crash). All of this app's delays and repeats (phone check,
// messages, hold ring, spinner, job polling, Bluetooth timeouts) share ONE
// system timer through this. Later has the same start/stop shape as
// Timer.Timer, so it's a drop-in replacement.
class Later {

    var at as Number = 0;       // System.getTimer() when due
    var period as Number = 0;   // > 0 = repeats every period ms
    var cb as (Method() as Void) or Null = null;

    function initialize() {
    }

    function start(callback as Method() as Void, ms as Number, repeat as Boolean) as Void {
        stop();
        cb = callback;
        period = repeat ? ms : 0;
        at = System.getTimer() + ms;
        Sched.add(self);
    }

    function stop() as Void {
        if (cb != null) {
            cb = null;
            Sched.remove(self);
        }
    }
}

module Sched {

    const MIN_MS = 50; // shortest wait Connect IQ timers allow

    var jobs as Array<Later> = [] as Array<Later>;
    var timer as Timer.Timer or Null = null;

    function add(j as Later) as Void {
        jobs.add(j);
        arm();
    }

    function remove(j as Later) as Void {
        jobs.remove(j);
        arm();
    }

    // (Re)start the one system timer for the earliest job.
    function arm() as Void {
        if (timer == null) {
            timer = new Timer.Timer();
        }
        var t = timer as Timer.Timer;
        t.stop();
        if (jobs.size() == 0) {
            return;
        }
        var next = jobs[0].at;
        for (var i = 1; i < jobs.size(); i++) {
            if (jobs[i].at < next) {
                next = jobs[i].at;
            }
        }
        var wait = next - System.getTimer();
        t.start(new Lang.Method(Sched, :fire), wait < MIN_MS ? MIN_MS : wait, false);
    }

    function fire() as Void {
        var now = System.getTimer();
        var due = [] as Array<Later>;
        for (var i = 0; i < jobs.size(); i++) {
            if (jobs[i].at <= now + 5) {
                due.add(jobs[i]);
            }
        }
        for (var i = 0; i < due.size(); i++) {
            var j = due[i];
            if (j.period > 0) {
                j.at = now + j.period;
            } else {
                jobs.remove(j);
            }
        }
        for (var i = 0; i < due.size(); i++) {
            var j = due[i];
            var cb = j.cb; // read now: an earlier callback may have stopped this job
            if (cb != null) {
                if (j.period == 0) {
                    j.cb = null; // one-shot is done (its callback may start it again)
                }
                (cb as Method() as Void).invoke();
            }
        }
        arm();
    }
}
