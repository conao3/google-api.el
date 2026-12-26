# Stage 1 review

Full review of .dir-locals.el, Keg, Makefile, google-api.el, google-calendar-api.el, test/google-api-tests.el, test/mock_server.py at 8fd0ed79752056c4be7db118ca810adcae6d66ec. All four findings await independent verification. No deletion is authorized by this report.

## 1. Redundant wrapper

`test/google-api-tests.el:168,183-184`

google-api-test--generate-request has one caller and only supplies a constant alist to google-api-test--call-method. Inlining the call preserves the wire-format assertion.

## 2. Duplicated logic

`google-api.el:315-317,359-361`

Both loops validate a parameters object and copy its entries into a destination hash table. A shared helper must preserve method overrides and the per-method copy.

## 3. Validation gap

`google-api.el:81-82,89-95,104`

Explicit schemas null passes the object check because JSON null and an absent key both become nil. An array fails the same check. Distinguish key presence if enforcing object type for supplied schemas.

## 4. Dropped path argument

`google-api.el:184-190,212-214,321-328`

A malformed method can require a path parameter absent from its template. The caller must supply it, but expansion ignores it and query construction skips it. The probe returns https://example.org/items with nil query for id 42. Check template consistency at generation.

## Offline validation probes

Run with the baseline load path. The first result contains a nil schemas value. The second captures the arguments before transport.

```elisp
(require 'google-api)
(prin1 (google-api-parse-discovery "{\"baseUrl\":\"https://example.org\",\"schemas\":null}"))
(let ((doc (google-api-parse-discovery "{\"baseUrl\":\"https://example.org\",\"methods\":{\"get\":{\"id\":\"get\",\"path\":\"items\",\"httpMethod\":\"GET\",\"parameters\":{\"id\":{\"location\":\"path\",\"required\":true}}}}}")))
 (cl-letf (((symbol-function 'google-api--request) #'list))
  (prin1 (funcall (cdar (google-api-generate-methods doc)) '(("id" . "42"))))))
```

## Other checks

- No unconditional passes among 34 Cort cases. The two loopback runs cover distinct backends.
- No slow fixed sleeps. Both 50 ms accept-process-output calls wait for events under deadlines.
- No dead compatibility path. Calendar aliases and class identity are exercised at test/google-api-tests.el:287-292.
- No actionable comments repeating implementation. The dot-segment comment explains HTTP normalization.
