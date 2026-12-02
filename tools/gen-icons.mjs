#!/usr/bin/env node
// Copies Lucide's icon geometry into icons.json for the preview's `icon` nodes.
// Usage: node tools/gen-icons.mjs [path/to/lucide-react/dist/esm/icons]
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const dir = process.argv[2] ?? join(here, "../../axiom/node_modules/lucide-react/dist/esm/icons");
const out = join(here, "..", "icons.json");

const tags = new Set(["path", "circle", "rect", "line", "polyline", "polygon", "ellipse"]);
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");

// Lucide ships one module per icon: `name`, a `node` array of [tag, attrs] pairs, and aliases.
const balanced = (src, i) => {
  let depth = 0, str = false, esc = false;
  for (let j = i; j < src.length; j++) {
    const c = src[j];
    if (str) { if (esc) esc = false; else if (c === "\\") esc = true; else if (c === '"') str = false; continue; }
    if (c === '"') str = true;
    else if (c === "[") depth++;
    else if (c === "]" && --depth === 0) return src.slice(i, j + 1);
  }
  return null;
};

const icons = {};
const aliases = {};
for (const file of readdirSync(dir).sort()) {
  if (!file.endsWith(".mjs")) continue;
  const src = readFileSync(join(dir, file), "utf8");
  const name = /name:\s*"([^"]+)"/.exec(src)?.[1];
  if (!name) continue;
  const start = src.indexOf("node:");
  const nodeSrc = start < 0 ? null : balanced(src, src.indexOf("[", start));
  if (!nodeSrc) continue;
  let data;
  try {
    data = JSON.parse(nodeSrc.replace(/(\w+):/g, '"$1":').replace(/,\s*([\]}])/g, "$1"));
  } catch { continue; }
  const parts = [];
  for (const [tag, attrs] of data) {
    if (!tags.has(tag)) continue;
    const a = Object.keys(attrs)
      .filter((k) => k !== "key" && !k.startsWith("stroke"))
      .sort()
      .map((k) => `${k}="${esc(String(attrs[k]))}"`)
      .join(" ");
    parts.push(`<${tag} ${a}/>`);
  }
  if (parts.length) icons[name] = parts.join("");
  const alias = /aliases:\s*(\[[^\]]*\])/.exec(src)?.[1];
  if (alias) {
    try {
      for (const x of JSON.parse(alias.replace(/(\w+):/g, '"$1":'))) aliases[x] = name;
    } catch {}
  }
}
writeFileSync(out, JSON.stringify({ icons, aliases }));
console.log(`${Object.keys(icons).length} icons, ${Object.keys(aliases).length} aliases → ${out}`);
