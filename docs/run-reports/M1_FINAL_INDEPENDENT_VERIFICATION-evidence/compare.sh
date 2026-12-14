set -eu
d=$(dirname "$0")
for c in Debug Release; do
 python3 -B conformance-runs/M1/final-remediation/verify-remediation.py "$PWD" "$d/out-$c" "$d/generated" >"$d/$c.compare" 2>&1
done
python3 -B "$d/check.py"
