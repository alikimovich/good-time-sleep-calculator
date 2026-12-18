// Exact at exact.pin has no music-library grant and refuses raw Info.plist keys.
// Extend the localized purpose table in the Apple builder in memory before signing.
// The CLI launches that builder in the shared checkout, outside this bunfig's scope.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const app = resolve(import.meta.dir, '..');
if (process.argv[1] === resolve(app, 'exact.mjs')) {
  process.env.BUN_OPTIONS = [process.env.BUN_OPTIONS, '--preload=' + import.meta.path].filter(Boolean).join(' ');
}
if (process.env.EXACT_APP_DIR === app && process.argv[1]?.endsWith('/host/apple/build.mjs')) {
  Bun.plugin({
    name: 'good-time-music-purpose',
    setup(build) {
      build.onLoad({ filter: /\/host\/apple\/plist\.mjs$/ }, ({ path }) => {
        console.log("Adding localized music permission");
        const source = readFileSync(path, 'utf8');
        const marker = 'const bound = appleImplementations(app.dir, target, extensions, contractSources);';
        if (!source.includes(marker)) throw Error('Recheck music library usage strings against the Exact pin');
        return { loader: 'js', contents: source.replace(marker, `
          if (target === 'ios') {
            const purposes = Object.fromEntries(reach.locales.map(locale => {
              const text = JSON.parse(readFileSync(resolve(app.dir, 'strings', locale + '.json'), 'utf8'))['purpose.music'];
              if (!text) throw Error('Missing music library purpose in ' + locale);
              return [locale, text];
            }));
            reach = { ...reach, usage: { ...reach.usage, NSAppleMusicUsageDescription: purposes } };
          }
          ${marker}`) };
      });
    },
  });
}
