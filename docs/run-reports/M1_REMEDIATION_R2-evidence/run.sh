set -eu
d=/private/tmp/r2
bash $d/native.sh "$1" "$1"
python3 -B conformance-runs/M1/final-remediation/verify-remediation.py "$PWD" "$d/artifacts-$1" "$d/generated" >$d/$1-compare.txt 2>&1
