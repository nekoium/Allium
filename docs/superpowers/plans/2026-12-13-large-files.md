# #11 — v0.2.1

1. Add optional large-file size to file records. Measure native staging output, confirm before publishing, stream and hash outside the record lock. Preserve the original time, 20 MiB image/folder limits and legacy records.
2. Negotiate large files separately. Exchange metadata before bytes, use separate HTTP connections for push/pull, and publish only verified blobs. Expose receiver progress, persisted local cancel and full restart in the inbox.
3. Test with a throttled 80 MiB stream, concurrent text and PDF, corruption, interruption, legacy negotiation, limits and cancellation. Run Flutter analysis/tests, build both targets, and document release behavior.
