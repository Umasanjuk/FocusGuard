# Audience and AI decision

Intended groups are 13–15, 16–17 and adults. Verify the listing, artwork and actual distribution match. New onboarding rejects unsupported ages before saving, but asks for name, email and phone on the same form before age validation. Display age does not change the immutable onboarding age. Historical v7 profiles can include ages below 13. Do not infer legal eligibility from the cognitive/wellness split at 30.

Before launch review jurisdictions where teens count as children, parental consent, retention and rights. Consider a neutral eligibility step before contact entry. Exclude markets pending review if needed. [Play target audience guidance](https://support.google.com/googleplay/android-developer/answer/9867159).

**Recommendation awaiting approval** — Defer contact fields until account linking. Current validators, non-null SQLite columns, unique email, three-field vault and readers require coordinated changes. An encrypted, versioned absence representation could retain v7. Nullable SQL fields require an approved v8 migration. Never create fake addresses or phone numbers.

**B06 remains closed.** No live Gemini, upload or API key in this build. The [Gemini API terms](https://ai.google.dev/gemini-api/terms) cover API clients likely to be used by people under 18. A feature-only age gate cannot establish compliance for a 13+ app. Require documented provider eligibility or a separate compliant product strategy, server-side authorization, privacy review and updated disclosures before any live integration. Paid billing alone does not resolve eligibility.
