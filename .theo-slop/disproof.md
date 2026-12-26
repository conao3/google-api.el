# Stage 2 independent review

Pinned audit `f59f69fab172fa1420fb4b0f972982518592b0f3`

Of four audit findings, 1 survived, 3 were disproved and 0 were vetoed. Only finding 4 warrants a correction.

## 1. Redundant wrapper (disproved)

`test/google-api-tests.el:168,183-184`

The wrapper is live. The assertion at test/google-api-tests.el:168 names the successful fixture alongside the two negative calls at 169-171. Lines 183-188 pair its reserved path and false flag with the expected wire data. Inlining would move these literals into the assertion without improving coverage or removing a test run.

## 2. Duplicated logic (disproved)

`google-api.el:315-317,359-361`

Document parameters populate an empty shared table once. Each selected method overlays its own entries on a copy (google-api.el:306,315-317,355-361,373-374). Both traversals are necessary. The fixture at test/google-api-tests.el:173-188 relies on id changing from query to path while flag remains shared. A helper would only centralize three lines and must still isolate siblings.

## 3. Validation gap (disproved)

`google-api.el:81-82,89-95,104`

Explicit null and omission both pass validation, but the returned hash table retains the distinction. For a baseUrl document, gethash with an absent sentinel returns nil for schemas:null and the sentinel for omission. The empty table from google-api--object is discarded at 104. The README promises preservation, and test/google-api-tests.el:164-165 rejects an array while 229-232 accepts omission. Neither requires rejecting null. The schema lookup at 93 assumes a known fixture. Tightening the shared validator would change accepted inputs for parse, file, fetch and generation (114,128,300,349) without a demonstrated failure.

## 4. Dropped path argument (survived)

`google-api.el:184-190,212-214,321-328`

Use baseUrl https://example.org and a GET method with id get, path items and required path parameter id. Generation checks template syntax only (308-317). Omitting id fails the required check (184-190). Supplying 42 or 43 satisfies it, but expansion only visits placeholders (217-233) and query assembly skips path entries (191-215). Both calls reach google-api--request with https://example.org/items and nil query (321-330). No transport step receives the identifier. Existing missing-value and malformed-template cases do not exercise this direction of mismatch.

For a selected method, check required path names against exact {name} and {+name} expressions after merging overrides. Signal google-api-discovery-error before transport for this mismatch. Retain selected-only compilation (test/google-api-tests.el:190-199,211-228,237-239), query overrides, and valid simple and reserved paths (test/mock_server.py). Do not infer a need to reject optional definitions or change the callable signature.

## Verification and compatibility

Static review at the pinned commit via GitHub API. Cloud provisioning failed before shell startup. No new Emacs run. The 34 passing cases across ten runs are Stage 1 evidence only.

Keep the complete api-surface.before.txt inventory, including conditions, token classes, inherited slots, generated functions and callback behavior. The obsolete Calendar constructor, predicate and type remain in google-calendar-api.el and have direct consumers at test/google-api-tests.el:287-292.

Victim-sleep rule applies throughout. Lines 54 and 79 of test/google-api-tests.el wait for process events under deadlines. The abort test at 140-157 calls request-abort directly. No child sleep reduction proposed. Preserve both loopback backends at 136-138.

Separate performance lead (10wh.md). Recalculation from ten paired timings gives 16.43x geometric mean, 12.67x lower 95% endpoint and 8.08x minimum. This clears 1.5x for that fixture only. No parser replacement endorsed. Fixed order, a single Emacs 30.1 build and valid input leave native availability on Emacs 27.1, duplicate keys, numeric limits, trailing input and error translation unverified. The shared decoder also handles HTTP errors and successful responses (google-api.el:235-257).

CI lead (ci-wins.md). The workflow runs make check on three distinct Emacs versions. Local baseline timings cannot establish hosted cache savings or cancellation frequency. No verified CI savings or workflow changes.

No workflow or actions lock changes needed.
