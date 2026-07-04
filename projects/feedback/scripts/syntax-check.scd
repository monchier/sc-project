// One-shot parser check: compile (but DO NOT execute) every .scd in lib/.
// Run with: sclang projects/feedback/scripts/syntax-check.scd
// String:compile returns a Function if the source parses, nil if it does not.
(
var root   = PathName(thisProcess.nowExecutingPath).parentPath +/+ "..";
var libDir = root +/+ "lib";
var failed = 0;

PathName(libDir).files
	.select({ |f| f.extension == "scd" })
	.sort({ |a, b| a.fileName < b.fileName })
	.do({ |f|
		var src = File.readAllString(f.fullPath);
		var fn  = src.compile;
		if (fn.isNil) {
			("FAIL  " ++ f.fileName).postln;
			failed = failed + 1;
		} {
			("OK    " ++ f.fileName ++ "  (" ++ src.size ++ " chars)").postln;
		};
	});

if (failed > 0) {
	("--- % FAILED ---".format(failed)).postln;
	1.exit;
} {
	"--- all good ---".postln;
	0.exit;
};
)
