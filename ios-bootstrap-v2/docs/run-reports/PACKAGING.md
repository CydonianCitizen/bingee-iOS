# Package verification

The seal process enumerates every file except MANIFEST.json, records SHA-256, byte length and provenance, and checks that every relative Markdown destination is inside the package and exists. GitHub source paths and referenced source line ranges are checked in the exact pinned Android tree. Android-labeled byte copies match the corresponding Git blobs. Historical input bytes are checked against the preserved V1 manifest and newly produced native outputs have their own checksum list.

The archive contains specs, source-derived material, public licensed branding, synthetic inputs and sanitized test evidence. Text and source data were scanned for key material, password/token assignments and machine paths. The original raster assets have no textual or EXIF chunks. Review covered fixture titles, dates and provider-ID provenance. Local credential files, app databases, signing assets and build products stay outside the package.

A new temporary directory receives the completed ZIP. Its member list, CRCs, file counts, lengths and SHA-256 hashes must match the source manifest. Verify the ZIP with the adjacent SHA-256 sidecar. From the extracted folder run `python docs/run-reports/verify-package.py` to verify the unpacked files. [Verifier](verify-package.py) · [Manifest](../../MANIFEST.json)
