// Debug: print device list, env var, and exactly what the auto-detect
// logic decides.
(
var devices = ServerOptions.outDevices;
var env     = "FB_OUT_DEVICE".getenv;
var preferred = ["UltraLite-mk5"];

"---- devices ----".postln;
devices.do({ |d, i| "  [%]  <%>".format(i, d).postln });
"".postln;

"devices class: %".format(devices.class).postln;
"devices size:  %".format(devices.size).postln;
"".postln;

"env FB_OUT_DEVICE = <%>  (class: %)".format(env ? "<nil>", env.class).postln;
"".postln;

"---- match check ----".postln;
preferred.do({ |p|
	var match = devices.detect({ |d| d == p });
	var includes = devices.includes(p);
	"  preferred: <%>  ->  detect=<%>  includes=%".format(p, match ? "nil", includes).postln;
});
0.exit;
)
