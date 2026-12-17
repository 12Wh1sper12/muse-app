// Builds app/assets/web_libs/: offline copies of the libraries front-end
// cards load from CDNs, the manifest Muse matches requests against
// (see lib/core/web/web_library.dart), and the libraries' licenses.
//
//   cd app/tool/web_libs && npm ci && npm run build
//
// Versions are pinned in package.json / package-lock.json. Every file here is
// a library's own build, copied or bundled with esbuild without changes,
// except the CSS files whose font and image URLs are pointed at /~lib/.
import { build } from 'esbuild';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const nm = path.join(here, 'node_modules');
const out = path.resolve(here, '../../assets/web_libs');
const licenses = path.join(out, 'licenses');

fs.rmSync(out, { recursive: true, force: true });
fs.mkdirSync(licenses, { recursive: true });

const pkg = (name) => JSON.parse(fs.readFileSync(path.join(nm, name, 'package.json'), 'utf8'));
const read = (file) => fs.readFileSync(path.join(nm, file));
const write = (file, data) => fs.writeFileSync(path.join(out, file), data);

// jsDelivr's npm paths, on its main host; mirrors are listed as host aliases.
const jsd = (p) => `https://cdn.jsdelivr.net/npm/${p}`;
const unpkg = (p) => `https://unpkg.com/${p}`;

const libraries = [];
const licensed = new Map();

function license(id, name, spdx, files) {
  if (licensed.has(name)) return licensed.get(name);
  const texts = [];
  for (const f of files) {
    const full = path.join(nm, name, f);
    if (fs.existsSync(full)) texts.push(fs.readFileSync(full, 'utf8').trim());
  }
  if (texts.length === 0) throw new Error(`no license text for ${name}`);
  const file = `${id}.txt`;
  fs.writeFileSync(
    path.join(licenses, file),
    `${name} ${pkg(name).version}\nLicense: ${spdx}\n\n${texts.join('\n\n')}\n`,
  );
  licensed.set(name, file);
  return file;
}

function add(entry) {
  const { id, name, spdx, licenseFiles = ['LICENSE', 'LICENSE.txt', 'LICENSE.md', 'license'] } = entry;
  const licenseFile = license(id.split('.')[0], name, spdx, licenseFiles);
  libraries.push({
    id,
    version: pkg(name).version,
    license: spdx,
    licenseFile: `licenses/${licenseFile}`,
    file: entry.file,
    type: entry.type,
    preload: entry.preload ?? false,
    ...(entry.global ? { global: entry.global } : {}),
    urls: entry.urls,
  });
}

function copy(from, file) {
  write(file, read(from));
}

async function bundle(file, contents, { format, globalName, vue } = {}) {
  const result = await build({
    stdin: { contents, resolveDir: here, loader: 'js' },
    bundle: true,
    minify: true,
    format,
    globalName,
    write: false,
    legalComments: 'inline',
    logLevel: 'error',
    target: ['es2020'],
    plugins: vue ? [vueExternal] : [],
  });
  write(file, result.outputFiles[0].contents);
}

// ESM builds share one Vue: theirs import it from Muse's copy.
const vueExternal = {
  name: 'vue-external',
  setup(b) {
    b.onResolve({ filter: /^vue$/ }, () => ({ path: '/~lib/vue.esm.js', external: true }));
  },
};

const esmEntry = (name) =>
  `export * from ${JSON.stringify(name)};\nimport * as m from ${JSON.stringify(name)};\nexport default (m.default ?? m);\n`;

// ---- global scripts Tavern Helper preloads ----

copy('jquery/dist/jquery.min.js', 'jquery.min.js');
add({
  id: 'jquery', name: 'jquery', spdx: 'MIT', file: 'jquery.min.js', type: 'script', preload: true,
  global: 'jQuery', urls: [jsd('jquery'), unpkg('jquery'), 'https://code.jquery.com/jquery.min.js'],
});

copy('jquery-ui/dist/jquery-ui.min.js', 'jquery-ui.min.js');
add({
  id: 'jquery-ui', name: 'jquery-ui', spdx: 'MIT', file: 'jquery-ui.min.js', type: 'script', preload: true,
  urls: [jsd('jquery-ui'), jsd('jquery-ui-dist/jquery-ui.min.js'), jsd('jquery-ui-dist/jquery-ui.js')],
});

const uiImages = path.join(nm, 'jquery-ui/dist/themes/base/images');
for (const img of fs.readdirSync(uiImages)) {
  copy(`jquery-ui/dist/themes/base/images/${img}`, `jquery-ui-${img}`);
  add({
    id: `jquery-ui.${img}`, name: 'jquery-ui', spdx: 'MIT', file: `jquery-ui-${img}`, type: 'asset',
    urls: [jsd(`jquery-ui/dist/themes/base/images/${img}`), jsd(`jquery-ui/themes/base/images/${img}`)],
  });
}
write(
  'jquery-ui.min.css',
  read('jquery-ui/dist/themes/base/jquery-ui.min.css')
    .toString('utf8')
    .replace(/url\("?images\/([^")]+)"?\)/g, 'url("/~lib/jquery-ui-$1")'),
);
add({
  id: 'jquery-ui.css', name: 'jquery-ui', spdx: 'MIT', file: 'jquery-ui.min.css', type: 'style', preload: true,
  urls: [jsd('jquery-ui/themes'), jsd('jquery-ui/dist/themes'), jsd('jquery-ui-dist/jquery-ui.min.css')],
});

// The package has no license file; its header says "Dual licensed under the
// MIT or GPL Version 2 licenses". Muse takes it under MIT.
fs.writeFileSync(
  path.join(licenses, 'jquery-ui-touch-punch.txt'),
  `jquery-ui-touch-punch ${pkg('jquery-ui-touch-punch').version}\nLicense: MIT (dual licensed MIT or GPL-2.0; used under MIT)\n\n` +
    'Copyright 2011-2014, Dave Furfero\n\n' + mitText() + '\n',
);
licensed.set('jquery-ui-touch-punch', 'jquery-ui-touch-punch.txt');
copy('jquery-ui-touch-punch/jquery.ui.touch-punch.min.js', 'jquery.ui.touch-punch.min.js');
add({
  id: 'jquery-ui-touch-punch', name: 'jquery-ui-touch-punch', spdx: 'MIT', file: 'jquery.ui.touch-punch.min.js',
  type: 'script', preload: true, urls: [jsd('jquery-ui-touch-punch')],
});

copy('lodash/lodash.min.js', 'lodash.min.js');
add({
  id: 'lodash', name: 'lodash', spdx: 'MIT', file: 'lodash.min.js', type: 'script', preload: true, global: '_',
  urls: [jsd('lodash'), unpkg('lodash')],
});

await bundle('zod.global.js', `import * as zod from 'zod';\nwindow.z = zod.z ?? zod;\n`, { format: 'iife' });
add({
  id: 'zod', name: 'zod', spdx: 'MIT', file: 'zod.global.js', type: 'script', preload: true, global: 'z',
  urls: [jsd('zod')],
});

await bundle('yaml.global.js', `import * as YAML from 'yaml';\nwindow.YAML = YAML;\n`, { format: 'iife' });
add({
  id: 'yaml', name: 'yaml', spdx: 'ISC', file: 'yaml.global.js', type: 'script', preload: true, global: 'YAML',
  urls: [jsd('yaml')],
});

copy('toastr/build/toastr.min.js', 'toastr.min.js');
// toastr's package carries no license file; its source header and
// package.json point to MIT.
fs.writeFileSync(
  path.join(licenses, 'toastr.txt'),
  `toastr ${pkg('toastr').version}\nLicense: MIT\n\nCopyright 2012-2015 John Papa, Hans Fjällemark, and Tim Ferrell.\n\n` +
    mitText() + '\n',
);
licensed.set('toastr', 'toastr.txt');
add({
  id: 'toastr', name: 'toastr', spdx: 'MIT', file: 'toastr.min.js', type: 'script', preload: true, global: 'toastr',
  urls: [jsd('toastr'), 'https://cdnjs.cloudflare.com/ajax/libs/toastr.js/latest/toastr.min.js'],
});
copy('toastr/build/toastr.min.css', 'toastr.min.css');
add({
  id: 'toastr.css', name: 'toastr', spdx: 'MIT', file: 'toastr.min.css', type: 'style', preload: true,
  urls: [jsd('toastr/build/toastr.min.css'), jsd('toastr/build/toastr.css'),
    'https://cdnjs.cloudflare.com/ajax/libs/toastr.js/latest/toastr.min.css'],
});

// The full build: a superset of the runtime-only build Tavern Helper loads,
// so in-DOM templates work too.
copy('vue/dist/vue.global.prod.js', 'vue.global.js');
add({
  id: 'vue', name: 'vue', spdx: 'MIT', file: 'vue.global.js', type: 'script', preload: true, global: 'Vue',
  urls: [jsd('vue'), unpkg('vue')],
});

copy('vue-router/dist/vue-router.global.prod.js', 'vue-router.global.js');
add({
  id: 'vue-router', name: 'vue-router', spdx: 'MIT', file: 'vue-router.global.js', type: 'script', preload: true,
  global: 'VueRouter', urls: [jsd('vue-router'), unpkg('vue-router')],
});

copy('@tailwindcss/browser/dist/index.global.js', 'tailwindcss.browser.js');
add({
  id: 'tailwindcss', name: '@tailwindcss/browser', spdx: 'MIT', file: 'tailwindcss.browser.js', type: 'script',
  preload: true, urls: [jsd('@tailwindcss/browser'), unpkg('@tailwindcss/browser')],
});

// ---- Font Awesome: CSS (MIT), fonts (OFL-1.1), icons (CC-BY-4.0) ----

const faVersions = ['6.4.0', '6.4.2', '6.5.1', '6.5.2', '6.6.0', '6.7.1', '6.7.2', '7.0.0', '7.0.1', '7.1.0'];
const faCdnjs = (p) => faVersions.map((v) => `https://cdnjs.cloudflare.com/ajax/libs/font-awesome/${v}/${p}`);
for (const font of fs.readdirSync(path.join(nm, '@fortawesome/fontawesome-free/webfonts'))) {
  copy(`@fortawesome/fontawesome-free/webfonts/${font}`, font);
  add({
    id: `fontawesome.${font}`, name: '@fortawesome/fontawesome-free', spdx: 'CC-BY-4.0 AND OFL-1.1 AND MIT',
    file: font, type: 'asset',
    urls: [jsd(`@fortawesome/fontawesome-free/webfonts/${font}`), ...faCdnjs(`webfonts/${font}`)],
  });
}
write(
  'fontawesome.all.min.css',
  read('@fortawesome/fontawesome-free/css/all.min.css')
    .toString('utf8')
    .replace(/url\(\.\.\/webfonts\//g, 'url(/~lib/'),
);
add({
  id: 'fontawesome', name: '@fortawesome/fontawesome-free', spdx: 'CC-BY-4.0 AND OFL-1.1 AND MIT',
  file: 'fontawesome.all.min.css', type: 'style', preload: true,
  urls: [jsd('@fortawesome/fontawesome-free'), ...faCdnjs('css')],
});

// ---- ES modules cards import from URLs (jsDelivr's /+esm and friends) ----

copy('vue/dist/vue.esm-browser.prod.js', 'vue.esm.js');
add({
  id: 'vue.esm', name: 'vue', spdx: 'MIT', file: 'vue.esm.js', type: 'module',
  urls: [jsd('vue/+esm'), jsd('vue/dist/vue.esm-browser.js'), jsd('vue/dist/vue.esm-browser.prod.js'),
    unpkg('vue/dist/vue.esm-browser.js'), unpkg('vue/dist/vue.esm-browser.prod.js')],
});

await bundle('pinia.esm.js', esmEntry(path.join(nm, 'pinia/dist/pinia.esm-browser.prod.js')), { format: 'esm', vue: true });
add({ id: 'pinia', name: 'pinia', spdx: 'MIT', file: 'pinia.esm.js', type: 'module', urls: [jsd('pinia'), unpkg('pinia')] });
copy('pinia/dist/pinia.iife.prod.js', 'pinia.global.js');
add({
  id: 'pinia.global', name: 'pinia', spdx: 'MIT', file: 'pinia.global.js', type: 'script', global: 'Pinia',
  urls: [jsd('pinia/dist/pinia.iife.js'), jsd('pinia/dist/pinia.iife.prod.js')],
});

await bundle('vue-router.esm.js', esmEntry(path.join(nm, 'vue-router/dist/vue-router.esm-browser.prod.js')), { format: 'esm', vue: true });
add({
  id: 'vue-router.esm', name: 'vue-router', spdx: 'MIT', file: 'vue-router.esm.js', type: 'module',
  urls: [jsd('vue-router/+esm'), jsd('vue-router/dist/vue-router.esm-browser.js')],
});

const modules = [
  ['zod', 'zod', 'MIT'],
  ['yaml', 'yaml', 'ISC'],
  ['klona', 'klona', 'MIT'],
  ['async-wait-until', 'async-wait-until', 'MIT'],
  ['json5', 'json5', 'MIT'],
  ['compare-versions', 'compare-versions', 'MIT'],
  ['jsonrepair', 'jsonrepair', 'ISC'],
  ['marked', 'marked', 'MIT'],
  ['dexie', 'dexie', 'Apache-2.0'],
];
for (const [id, name, spdx] of modules) {
  const file = `${id}.esm.js`;
  await bundle(file, esmEntry(name), { format: 'esm' });
  const urls = [jsd(`${name}/+esm`)];
  // Packages with no global build: any URL of the package is the module.
  if (!['zod', 'yaml', 'json5', 'marked', 'dexie'].includes(id)) urls.push(jsd(name), unpkg(name));
  add({
    id: `${id}.esm`, name, spdx, file, type: 'module', urls,
    licenseFiles: ['LICENSE', 'LICENSE.md', 'license', 'NOTICE'],
  });
}

// Global builds of the module libraries some cards load as plain scripts.
copy('json5/dist/index.min.js', 'json5.global.js');
add({ id: 'json5.global', name: 'json5', spdx: 'MIT', file: 'json5.global.js', type: 'script', global: 'JSON5', urls: [jsd('json5')] });
copy('marked/lib/marked.umd.js', 'marked.global.js');
add({ id: 'marked.global', name: 'marked', spdx: 'MIT', file: 'marked.global.js', type: 'script', global: 'marked', urls: [jsd('marked')] });
copy('dexie/dist/dexie.min.js', 'dexie.global.js');
add({ id: 'dexie.global', name: 'dexie', spdx: 'Apache-2.0', file: 'dexie.global.js', type: 'script', global: 'Dexie', urls: [jsd('dexie')] });

const manifest = {
  version: 1,
  note: 'Generated by app/tool/web_libs/build.mjs. Do not edit by hand.',
  hostAliases: Object.fromEntries(
    ['testingcf', 'fastly', 'gcore', 'quantil', 'originfastly'].map((h) => [`${h}.jsdelivr.net`, 'cdn.jsdelivr.net']),
  ),
  libraries,
};
write('manifest.json', JSON.stringify(manifest, null, 2) + '\n');

const total = fs.readdirSync(out).filter((f) => f !== 'licenses').reduce((n, f) => n + fs.statSync(path.join(out, f)).size, 0);
console.log(`${libraries.length} entries, ${(total / 1024).toFixed(0)} KB`);

function mitText() {
  return `Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.`;
}
