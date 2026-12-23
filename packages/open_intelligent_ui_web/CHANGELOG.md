## 3.3.0

- **Fixed: `HtmlView` cut off its page in compiled web apps.** Its automatic height did not
  work there, so it stayed at 360 px. It works now, compiled to JavaScript or to WebAssembly.
- Fixed: on the web, a changed YouTube id loads the new video, and the frame's title follows
  the answer.
- In native apps, the YouTube player's page can open only YouTube pages, no longer other Google
  sites. Not tested with playback on a real device.
- Docs: what `HtmlView` and `YouTube` load from the network without
  `OpenUiServices.imageLoader`.
- Docs: a clearer README.

---

## 3.2.0

- No code changes.
- pub.dev page: a clearer description, search topics, and links to this package's folder
  and the issue tracker.
- Added an example and a screenshot.

---

## 3.1.0

- First release: HtmlView and YouTube, split from open_intelligent_ui.
