# PerchanceLocal — build + install with SideStore

Runs any Perchance generator inside a native shell. Internet traffic behaves
like Safari (AI text plugin, hosted image plugin, uploads all work).
`fetch()` calls to `127.0.0.1` / `localhost` (Draw Things) are executed by
native URLSession, which is not subject to CORS.

## Option A — no Mac (GitHub builds it for free)

1. Free GitHub account → create a new repo → upload all files from this zip
   (easiest on iPhone with the free Working Copy app: clone the repo, copy the
   files in, commit, push — or use github.com Upload in Safari).
2. Open the repo → Actions tab → enable workflows → run
   "Build unsigned IPA" (it also runs automatically on every push).
3. When it finishes, download the `PerchanceLocal-unsigned-ipa` artifact,
   unzip it in Files, open the `.ipa` with SideStore to install.
   (GitHub's free tier covers this easily: a build takes ~3 Mac minutes.)

## Option B — Mac with Xcode 15+ and your Apple ID

1. Unzip, open `PerchanceLocal.xcodeproj` in Xcode.
2. Select the PerchanceLocal target → Signing & Capabilities:
   set Team to your Apple ID, and change the Bundle Identifier to something
   unique, e.g. `com.yourname.PerchanceLocal`.
3. Product → Archive (choose "Any iOS Device" as destination).
4. Distribute App → Development → Export. Save the `.ipa`.
5. AirDrop / send the `.ipa` to your iPhone, open it with SideStore to install.
   (Counts toward the free-account 3-app limit; refresh in SideStore ~weekly.)

Fallback if the project file misbehaves on your Xcode version: create a fresh
iOS App project (SwiftUI, no Core Data/tests), delete its Swift file, paste in
`PerchanceLocalApp.swift`, replace its Info.plist with this one, set the
deployment target to iOS 17. Same result.

## Use

1. In Draw Things: enable API Server, same port as your code uses (default 7860).
2. Open PerchanceLocal, it loads your generator. Type any `perchance.org/...`
   URL in the bar to run other generators.
3. Keep Draw Things alive (Picture-in-Picture) while generating.

## Notes

- The app has its own storage sandbox (fresh logins, fresh kv-plugin saves —
  separate from Safari). Running is best done here; keep editing in Safari.
- Generations contact Draw Things over plain HTTP on this same phone only.
- Only `fetch()` is bridged. `XMLHttpRequest` to loopback is left alone.
