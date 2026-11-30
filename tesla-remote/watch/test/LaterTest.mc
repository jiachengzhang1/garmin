import Toybox.Lang;
import Toybox.Test;

(:test)
class LaterCounter {
    var n as Number = 0;
    var other as Later or Null = null;
    function initialize() {
    }
    function hit() as Void {
        n += 1;
    }
    function stopOther() as Void {
        n += 1;
        if (other != null) {
            (other as Later).stop();
        }
    }
}

// Many delays share one system timer: due jobs run once, repeats stay,
// a stopped job never runs.
(:test)
function laterRunsDueJobsOnce(logger as Logger) as Boolean {
    var a = new LaterCounter();
    var b = new LaterCounter();
    var c = new LaterCounter();
    var one = new Later();
    var rep = new Later();
    var stopped = new Later();
    one.start(a.method(:hit), 0, false);
    rep.start(b.method(:hit), 1, true);
    stopped.start(c.method(:hit), 0, false);
    stopped.stop();
    Sched.fire();
    Test.assertEqual(a.n, 1);
    Test.assertEqual(b.n, 1);
    Test.assertEqual(c.n, 0);
    rep.at = 0; // pretend the repeat is due again
    Sched.fire();
    Test.assertEqual(a.n, 1); // one-shot doesn't run twice
    Test.assertEqual(b.n, 2);
    rep.stop();

    // A callback stopping another due job prevents it from running.
    var d = new LaterCounter();
    var e = new LaterCounter();
    var first = new Later();
    var second = new Later();
    d.other = second;
    first.start(d.method(:stopOther), 0, false);
    second.start(e.method(:hit), 0, false);
    Sched.fire();
    Test.assertEqual(d.n, 1);
    Test.assertEqual(e.n, 0);
    Test.assertEqual(Sched.jobs.size(), 0);
    return true;
}
