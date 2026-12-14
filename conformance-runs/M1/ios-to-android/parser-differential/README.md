# Defensive parser differential

`vectors.json` lists the five original M1.4 byte sequences and seven valid controls with sizes, SHA-256, exact Swift outcomes and case limits. The four original unknown-field cases have otherwise valid v3 framing and data. For depth, the 65 nested arrays are inside the root object. For the numeric case, the 1,025-byte rating token represents integer 9 exactly. The unknown-value case reaches the skipped-values budget before the global budget.

The independent global maximum is 12,000,000 JSON values and the actual encoded-byte limit is 52,428,800. The original vectors isolate the depth, number-token, key-length, unknown-key-count and skipped-value checks. There is no separate original-vector claim for the global budget. The maximum detailed normalization notices (256) caps reporting rather than acceptance. No bound or D-02 decision changed.

Run the exact packaged bytes against the pinned reader and validator as documented in `../harness/ANDROID.md`. Android outcomes and any newly demonstrated narrowing remain pending.
