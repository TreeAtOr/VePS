import { readFileSync, statSync } from 'node:fs';
const pkg = JSON.parse(readFileSync('package.json'));
for (const file of pkg.files) {
  if (!statSync(file).size) throw Error('Empty asset ' + file);
}
