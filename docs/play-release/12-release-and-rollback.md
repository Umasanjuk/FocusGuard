# Release and rollback

Release owner [NAME]. Incident contact [CONTACT]. Require privacy approval, real signing, artifact checks, device QA and production access before submitting.

1. Freeze a reviewed commit, build offline with a clean environment and record SDK, dependencies, versionName and versionCode. Initial version 1.0.0+1 is usable only if code 1 remains available. Increment the code for every new Play artifact, including test fixes. Promote an already-tested AAB unchanged where possible.
2. Archive AAB, APKs, SHA-256, signer fingerprints, per-build R8 mappings, optional Dart and native symbols, dependency report, policy answers, QA and release notes privately. Keep keys and passwords separate. Confirm Play has matching deobfuscation files.
3. Use internal and closed tracks first. [Staged percentages apply to updates only](https://support.google.com/googleplay/android-developer/answer/6346149). For the first production launch choose reviewed markets deliberately and schedule staffed monitoring. For updates consider 5%, 20%, 50%, 100% with at least 24 hours of evidence at each step and enough active installs.
4. Monitor Play vitals, crash and ANR reports, reviews, battery, consent, lock bypass and accessibility complaints. Stop expansion immediately for lost data, privacy incidents, failed startup, emergency lockout or persistent DND.
5. Halt an update rollout where available. Already updated users retain that build. For an initial launch assess unpublishing to limit new installs. Preserve incident evidence and communicate support guidance. Do not advise clearing user storage.
6. Rebuild the last known safe behavior with a higher versionCode and the same application ID and signing lineage. Verify data compatibility with the newest installed schema, rerun signed gates and distribute the corrected update. Never depend on a downgrade or switching signing keys.
