// rspeedy's configuration for miso build: the program mhs builds
// (.miso/lynx/index.js), with styles.css compiled in, as nix build does.
import { defineConfig } from '@lynx-js/rspeedy';
import { pluginReactLynx } from '@lynx-js/react-rsbuild-plugin';

export default defineConfig({
  source: { entry: './lynx-entry.js' },
  plugins: [pluginReactLynx()],
});
