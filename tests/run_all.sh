#!/usr/bin/env bash
# Runs every test, a few at a time, and prints the output of those that fail.
# Usage: tests/run_all.sh [test names...]     e.g. tests/run_all.sh test_water
# GODOT is the Godot .NET program to use (default: godot), JOBS how many tests to
# run at once (default: 4).
set -uo pipefail
cd "$(dirname "$0")/.."
export GODOT="${GODOT:-godot}"
OUT="$(mktemp -d)"
export OUT
trap 'rm -rf "$OUT"' EXIT

run_one() {
	local name="$1" log="$OUT/$1.log" from=$SECONDS flags=()
	# Tests that need a steady frame rate say so on their "Run:" line.
	if grep -q '^## Run:.*--fixed-fps 60' "tests/$name.gd"; then flags=(--fixed-fps 60); fi
	# Each gets its own user:// folder, so saved games don't get mixed up.
	XDG_DATA_HOME="$OUT/$name" timeout 600 "$GODOT" --headless "${flags[@]}" --path . -s "res://tests/$name.gd" \
		> "$log" 2>&1
	local code=$?
	if [ $code -eq 0 ] && grep -q "ALL TESTS PASSED" "$log" && ! grep -q "SCRIPT ERROR" "$log"; then
		echo "ok    $name ($((SECONDS - from)) s)"
	else
		touch "$OUT/failed"
		# In one go, so tests that finish together don't mix their output.
		echo "FAIL  $name (exit code $code)
$(grep -v -e 'mesh_get_surface_count' -e 'Parameter "m" is null' "$log" | tail -n 80)"
	fi
}
export -f run_one

settling() {
	"$GODOT" --headless --path . -s res://tests/make_settle_fixture.gd -- "$OUT/plot.bin" > "$OUT/plot.log" 2>&1 \
		&& dotnet run --project tests/csharp -c Release -- "$OUT/plot.bin" > "$OUT/settling.log" 2>&1
	if [ $? -eq 0 ]; then
		echo "ok    settling (.NET)"
	else
		touch "$OUT/failed"
		echo "FAIL  settling (.NET)"
		cat "$OUT/plot.log" "$OUT/settling.log" 2> /dev/null
	fi
}

names=("$@")
if [ ${#names[@]} -eq 0 ]; then
	for f in tests/test_*.gd; do names+=("$(basename "$f" .gd)"); done
	settling
fi
printf '%s\n' "${names[@]}" | xargs -P "${JOBS:-4}" -I{} bash -c 'run_one {}'
if [ -e "$OUT/failed" ]; then
	echo "SOME TESTS FAILED"
	exit 1
fi
echo "ALL TESTS PASSED"
