# R5 reproduction commands

Run from the repository root. The retained independent build under /tmp/final.f88ck9 was used for pre-edit checks only. The package checkout and generated fixture directory were reused for R5. Fresh build and result paths are required on replay. The large raw xcresults and build logs stay under the temporary run directory. Native summary includes hashes of the raw logs. Diagnostic log excerpts omit compiler commands.

```bash
T=/tmp/bingeeR5
A=/tmp/final.f88ck9
D=docs/run-reports
F=$D/M1_FINAL_INDEPENDENT_VERIFICATION-evidence
E=$D/M1_REMEDIATION_R5-evidence
mkdir "$T"
git rev-parse HEAD
git status --short >"$T/status"
git ls-files -co --exclude-standard -z | xargs -0 shasum -a 256 >"$T/before"
shasum -c "$F/implementation.sha256"
shasum -c "$F/SHA256SUMS"
ln -s "$A"/{Packages,generated,dd-Release} "$T/"
cp "$E"/*.{sh,py,swift} "$T/"
bash conformance-runs/M1/ios-to-android/harness/run-compiled-macos.sh "$A/mac" --filter SealProbe
bash "$T/before.sh" Release
unlink "$T/dd-Release"
mkdir "$T/trace"
cp -R Bingee{,.xcodeproj,Tests,UITests,Widgets} Config "$T/trace/"
(cd "$T/trace" && python3 "$T/trace.py" && bash "$T/trace.sh" Release)
(cd "$T/trace" && PHONE=94A513A1-186A-461E-8421-D3126E503F89 bash "$T/trace-pad.sh" Release)
```

The diagnostic checkout used the starting sources, with instrumentation only. Its iPad run overlapped the early Debug corpus work. The native builds had distinct derived data and overlapped. Replaying serially minimizes CPU contention. On a fresh machine supply GRDB 7.12.0 at Packages and generate the same fixture set with `python3 -B ios-bootstrap-v2/backup/fixtures/generate.py --boundary "$T/generated"`. Use the platform simulator IDs in the scripts or equivalent destinations. After remediation run the following against R5 sources.

```bash
bash "$T/build.sh" Debug
bash "$T/build.sh" Release
bash "$T/negative.sh" Debug
bash "$T/negative.sh" Release
bash "$T/focus.sh" Debug
bash "$T/run.sh" Debug
bash "$T/run.sh" Release
python3 "$T/verify.py"
bash "$E/inventory.sh"
python3 "$T/collect.py"
git ls-files -co --exclude-standard -z -- Bingee BingeeTests BingeeWidgets BingeeUITests Bingee.xcodeproj Config | xargs -0 shasum -a 256
(cd "$D/M1_REMEDIATION_R4-evidence" && shasum -c SHA256SUMS)
(cd "$D/M1_REMEDIATION_R4-evidence" && sed '/  SHA256SUMS$/,$d' SHA256SUMS | shasum -a 256)
(cd "$D/M1_REMEDIATION_R4-evidence" && shasum -c ../M1_REMEDIATION_R5-evidence/R4-payloads-v2.sha256)
shasum -c "$E/source.sha256"
(cd "$E" && shasum -c SHA256SUMS)
```

The first R4 command intentionally exposes the original failure. The native scripts continue collecting xcresult summaries on failure. Review the per-device totals and logs, including iterations. The collector writes the summaries and conformance copies into the R5 evidence directory, so use a separate checkout for fresh results.
