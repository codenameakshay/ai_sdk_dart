// Starts the Flutter app, and says so if that fails. `tool/site.dart` takes
// Flutter's own start call out of flutter_bootstrap.js, because the settings
// below can only be passed there.
const loading = document.getElementById('loading');
let started = false;

function failed(error) {
  if (started) return;
  console.error(error);
  document.getElementById('bar').remove();
  document.getElementById('status').textContent =
    'The demo could not start. Check your connection and reload the page. ' +
    'It needs a browser with WebAssembly and WebGL.';
}

addEventListener('error', (event) => failed(event.error ?? event), true);
addEventListener('unhandledrejection', (event) => failed(event.reason));
addEventListener('flutter-first-frame', () => {
  started = true;
  loading.remove();
}, { once: true });

const bootstrap = document.createElement('script');
bootstrap.src = 'flutter_bootstrap.js';
bootstrap.onload = () => _flutter.loader.load({
  config: {
    // Flutter gets the letters that no bundled font has from Google. Here it
    // finds nothing and draws a box instead.
    fontFallbackBaseUrl: 'no-other-fonts/',
    // GitHub Pages cannot send the headers that more threads need.
    forceSingleThreadedSkwasm: true,
  },
}).catch(failed);
document.head.append(bootstrap);
