# The demo site

The page at https://codenameakshay.github.io/ai_sdk_dart/, and the
[showcase app](../examples/showcase/README.md) with its recorded answers under
`demo/`.

| Path | What it is |
| --- | --- |
| `public/` | The pages, copied as they are. Plain HTML and CSS |
| `public/demo/` | The loading page of the app |
| `samples/` | The code on the first page. A test compares the two |
| `icon.svg` | The icon as a full square, for app icons. `public/icon.svg` has round corners |

## Build it

Run `flutter pub get` once in the root of the repository, then there:

```sh
make site
python3 -m http.server --directory build 8000
```

The pages expect the address of GitHub Pages, `/ai_sdk_dart/`. To look at them on
your machine, link it: `ln -s site build/ai_sdk_dart`. Then open
http://localhost:8000/ai_sdk_dart/.

`make site` fails if a link inside the site is broken, or if a page could load
something from another domain. Only the demo may, and only map images from
OpenStreetMap. Each page has a Content-Security-Policy that says the same to the
browser.

## Change it

- **Code samples:** change the file in `samples/`, then the page. If they differ,
  `dart test tool/site_test.dart` fails.
- **Pictures:** `make site && make site-pictures && make site` takes them again
  from the app, in light and dark. It needs Chrome. It loads real map images with
  a headless browser, and the policy of OpenStreetMap is against scripted use. So
  run it only when the pictures must change, and never in CI.
- **Numbers about the answers:** they stand in the two paragraphs `recorded` and
  `live-test` of `public/index.html`. `dart test tool/site_test.dart` compares them
  with the data of the showcase app.
- **Publish:** run the workflow "Demo site" on `main`, by hand. It needs the
  setting Pages > Source > GitHub Actions.
