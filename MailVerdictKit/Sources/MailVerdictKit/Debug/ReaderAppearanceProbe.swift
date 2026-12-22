#if DEBUG

    import Foundation

    /// A measurement of what a reader could see of each message body on the current page, run in
    /// the page's own engine through the debug bridge (`/reader/appearance`): for every visible
    /// text run, the contrast between its computed colour and the background composited behind it,
    /// in both schemes of an adaptive body, and whether switching scheme moved any box.
    ///
    /// A run that reads at 3:1 or better as written and below 3:1 in the dark drawing is text the
    /// dark drawing lost; text the sender wrote unreadable on purpose (a hidden preheader) is
    /// already below 3:1 as written and is not counted. Remote images never load in fixture mode,
    /// so text over a background image is measured against the colour under it.
    public enum ReaderAppearanceProbe {

        /// A function body for `callAsyncJavaScript` in the reader's client content world; returns
        /// the report as a JSON string.
        public static let script = #"""
            const parse = (value) => {
              let m = value.match(/^rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)(?:\s*[,/]\s*([\d.]+))?\s*\)$/);
              if (m) return [+m[1], +m[2], +m[3], m[4] === undefined ? 1 : +m[4]];
              m = value.match(/^color\(srgb\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)(?:\s*\/\s*([\d.]+))?\)$/);
              if (m) return [m[1] * 255, m[2] * 255, m[3] * 255, m[4] === undefined ? 1 : +m[4]];
              return [0, 0, 0, 0];
            };
            const over = (top, under) => [0, 1, 2].map((i) => top[i] * top[3] + under[i] * (1 - top[3])).concat(1);
            const channel = (c) => { c /= 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
            const lum = (c) => 0.2126 * channel(c[0]) + 0.7152 * channel(c[1]) + 0.0722 * channel(c[2]);
            const contrast = (a, b) => { const x = lum(a) + 0.05, y = lum(b) + 0.05; return x > y ? x / y : y / x; };
            const parent = (n) => n.parentElement || (n.getRootNode && n.getRootNode().host) || null;
            const pageBg = parse(getComputedStyle(document.body).backgroundColor);

            function backgroundOf(el) {
              const layers = [];
              let image = false;
              for (let n = el; n; n = parent(n)) {
                const cs = getComputedStyle(n);
                if (cs.backgroundImage && cs.backgroundImage !== "none") {
                  const stops = [...cs.backgroundImage.matchAll(/rgba?\([^)]*\)|color\(srgb[^)]*\)/g)]
                    .map((s) => parse(s[0])).filter((c) => c[3] > 0.5);
                  if (/gradient\(/.test(cs.backgroundImage) && stops.length) {
                    layers.push([0, 1, 2].map((i) => stops.reduce((s, c) => s + c[i], 0) / stops.length).concat(1));
                    break;
                  }
                  image = true;
                }
                const c = parse(cs.backgroundColor);
                if (c[3] > 0) { layers.push(c); if (c[3] >= 0.999) break; }
                if (n === document.body) break;
              }
              let out = pageBg[3] > 0 ? pageBg : [255, 255, 255, 1];
              for (let i = layers.length - 1; i >= 0; i--) out = over(layers[i], out);
              return { color: out, image };
            }

            function hidden(el) {
              for (let n = el; n && n.nodeType === 1; n = n.parentElement) {
                const cs = getComputedStyle(n);
                if (cs.display === "none" || cs.visibility === "hidden" || +cs.opacity < 0.1) return true;
                if (cs.overflow !== "visible" && (n.clientHeight <= 1 || n.clientWidth <= 1)) return true;
              }
              return false;
            }

            function measure(root) {
              const runs = [];
              const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
              for (let node = walker.nextNode(); node; node = walker.nextNode()) {
                const text = node.nodeValue.replace(/\s+/g, " ").trim();
                const el = node.parentElement;
                if (text.length < 2 || !el || el.tagName === "STYLE" || hidden(el)) continue;
                const range = document.createRange();
                range.selectNodeContents(node);
                const box = range.getBoundingClientRect();
                if (box.width < 1 || box.height < 1) continue;
                const bg = backgroundOf(el);
                const cs = getComputedStyle(el);
                const fill = cs.webkitTextFillColor && cs.webkitTextFillColor !== cs.color ? cs.webkitTextFillColor : cs.color;
                const fg = over(parse(fill), bg.color);
                runs.push({ text: text.slice(0, 48), chars: text.length, contrast: +contrast(fg, bg.color).toFixed(2),
                  fg: fg.slice(0, 3).map(Math.round), bg: bg.color.slice(0, 3).map(Math.round), overImage: bg.image });
              }
              return runs;
            }

            function boxes(host) {
              const out = [];
              const all = host.shadowRoot.querySelectorAll("*");
              const origin = host.getBoundingClientRect();
              out.push(origin.width, origin.height);
              for (const el of all) {
                const r = el.getBoundingClientRect();
                out.push(r.top - origin.top, r.left - origin.left, r.width, r.height);
              }
              return out;
            }

            const report = {
              lightDark: CSS.supports("color", "light-dark(#000, #fff)"),
              pageScheme: getComputedStyle(document.documentElement).colorScheme,
              pageBackground: getComputedStyle(document.body).backgroundColor,
              bodies: [],
            };
            for (const host of document.querySelectorAll(".mv-body")) {
              const root = host.shadowRoot;
              if (!root) continue;
              const inline = host.style.getPropertyValue("--mv-flow").trim();
              const adaptive = inline === "light" || inline === "dark";
              const entry = { id: host.id, adaptive, flow: inline || null,
                hostScheme: getComputedStyle(host).colorScheme, hostBackground: getComputedStyle(host).backgroundColor };
              if (adaptive) {
                host.style.setProperty("--mv-flow", "light");
                const light = measure(root);
                const lightBoxes = boxes(host);
                host.style.setProperty("--mv-flow", "dark");
                const dark = measure(root);
                const darkBoxes = boxes(host);
                host.style.setProperty("--mv-flow", inline);
                let moved = 0;
                for (let i = 0; i < Math.max(lightBoxes.length, darkBoxes.length); i++) {
                  if (Math.abs((lightBoxes[i] ?? 0) - (darkBoxes[i] ?? 0)) > 0.5) moved++;
                }
                const lost = [];
                light.forEach((run, i) => {
                  const other = dark[i];
                  if (run.contrast >= 3 && other && other.contrast < 3) lost.push({ ...other, lightContrast: run.contrast });
                });
                const chars = (runs) => runs.reduce((s, r) => s + r.chars, 0);
                Object.assign(entry, {
                  chars: chars(light),
                  belowInLight: chars(light.filter((r) => r.contrast < 3)),
                  belowInDark: chars(dark.filter((r) => r.contrast < 3)),
                  lostInDark: chars(lost), lost: lost.slice(0, 10), runsMatch: light.length === dark.length,
                  boxesMoved: moved, minDarkContrast: Math.min(...dark.map((r) => r.contrast), 99),
                });
              } else {
                const runs = measure(root);
                Object.assign(entry, { chars: runs.reduce((s, r) => s + r.chars, 0),
                  below: runs.filter((r) => r.contrast < 3).slice(0, 10) });
              }
              report.bodies.push(entry);
            }
            return JSON.stringify(report);
            """#
    }

#endif
