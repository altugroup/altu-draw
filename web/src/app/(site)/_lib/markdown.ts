// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * A small Markdown renderer for the public legal pages (docs/legal/public).
 *
 * It covers exactly what those texts use: YAML-ish front matter, headings,
 * paragraphs, bold, italic, bullet and numbered lists (nested by indent),
 * pipe tables, horizontal rules and bare links (URLs, www., e-mail and
 * well-known domains) and `code` spans. The input is our own repository content, never user
 * input, but all text is still HTML-escaped before inline formatting.
 *
 * Editor HTML comments are removed. Conditional blocks are kept or dropped
 * by flag:
 *
 *   <!-- IF altu-seller --> … <!-- ENDIF -->
 *   <!-- IF !self-hosted-web --> … <!-- ENDIF -->
 */

export type FrontMatter = Record<string, string>;

export interface RenderOptions {
  /** Flags for <!-- IF flag --> blocks; a missing flag counts as off. */
  flags?: Record<string, boolean>;
  /** Replacement text for {{NAME}} placeholders (plain text, escaped). */
  placeholders?: Record<string, string>;
  /** Rewrites an absolute link (e.g. https://draw.altu.se/privacy → /sv/privacy). */
  rewriteHref?: (href: string) => string;
}

export interface Heading {
  depth: number;
  id: string;
  text: string;
}

export interface Rendered {
  frontMatter: FrontMatter;
  headings: Heading[];
  html: string;
  /** The first h1's text, which the page shows as its title. */
  title: string | null;
}

// ---------------------------------------------------------------------------
// Pre-processing

export function splitFrontMatter(source: string): { body: string; frontMatter: FrontMatter } {
  const text = source.replace(/\r\n?/g, "\n");
  const match = /^---\n([\s\S]*?)\n---\n/.exec(text);
  if (!match) return { body: text, frontMatter: {} };
  const frontMatter: FrontMatter = {};
  for (const line of match[1].split("\n")) {
    const pair = /^([A-Za-z_][\w-]*):\s*(.*)$/.exec(line);
    if (pair) frontMatter[pair[1]] = pair[2].trim().replace(/^(["'])(.*)\1$/, "$2");
  }
  return { body: text.slice(match[0].length), frontMatter };
}

const IF_BLOCK = /<!--\s*IF\s+(!?)([\w-]+)\s*-->([\s\S]*?)<!--\s*ENDIF\s*-->/g;

export function applyConditionals(text: string, flags: Record<string, boolean> = {}): string {
  let previous: string;
  let current = text;
  // Repeat so a block that contains another block resolves from the inside out.
  do {
    previous = current;
    current = current.replace(IF_BLOCK, (_all, negate: string, flag: string, body: string) => {
      const on = Boolean(flags[flag]);
      return (negate ? !on : on) ? body : "";
    });
  } while (current !== previous);
  return current;
}

export function stripComments(text: string): string {
  return text.replace(/<!--[\s\S]*?-->/g, "");
}

// ---------------------------------------------------------------------------
// Inline

export function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

const TRAILING_PUNCTUATION = /[.,;:!?)\]]+$/;
// Order matters: e-mail before domain, URL before domain.
const LINK =
  /([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})|(https?:\/\/[^\s<>"]+)|(?<![\w@./-])((?:www\.)?(?:[a-z0-9-]+\.)+(?:com|se|eu|org|net|io)(?:\/[^\s<>"]*)?)(?![\w@-])/g;

function linkHtml(text: string, href: string, rewrite?: (href: string) => string): string {
  const finalHref = rewrite ? rewrite(href) : href;
  const external = /^https?:/.test(finalHref);
  const attrs = external ? ' rel="noopener noreferrer"' : "";
  return `<a href="${escapeHtml(finalHref)}"${attrs}>${escapeHtml(text)}</a>`;
}

/** Inline Markdown → HTML. Placeholders, links, **bold**, *italic*. */
export function renderInline(raw: string, options: RenderOptions = {}): string {
  const tokens: string[] = [];
  const keep = (html: string) => `\u0000${tokens.push(html) - 1}\u0000`;

  let text = raw.replace(/\{\{\s*([A-Z_]+)\s*\}\}/g, (_all, name: string) => {
    const value = options.placeholders?.[name];
    return keep(
      value === undefined
        ? `<mark class="placeholder">[${escapeHtml(name)}]</mark>`
        : escapeHtml(value),
    );
  });

  // `code` spans: kept verbatim, no links or emphasis inside.
  text = text.replace(/`([^`]+)`/g, (_all, code: string) => keep(`<code>${escapeHtml(code)}</code>`));

  text = text.replace(LINK, (match: string, email?: string, url?: string, domain?: string) => {
    let core = match;
    const tail = TRAILING_PUNCTUATION.exec(core)?.[0] ?? "";
    // Keep a closing parenthesis that belongs to the URL, e.g. …/Foo_(bar).
    let trailing = tail;
    if (tail.startsWith(")") && (core.match(/\(/g)?.length ?? 0) >= (core.match(/\)/g)?.length ?? 0)) {
      trailing = tail.slice(1);
    }
    core = core.slice(0, core.length - trailing.length);
    if (email) return keep(linkHtml(core, `mailto:${core}`)) + trailing;
    if (url) return keep(linkHtml(core, core, options.rewriteHref)) + trailing;
    if (domain) return keep(linkHtml(core, `https://${core}`, options.rewriteHref)) + trailing;
    return match;
  });

  text = escapeHtml(text);
  text = text.replace(/\*\*([^*]+?)\*\*/g, "<strong>$1</strong>");
  text = text.replace(/(^|[^*\w])\*([^*\s][^*]*?)\*(?![*\w])/g, "$1<em>$2</em>");
  text = text.replace(/(^|[^\w])_([^_\s][^_]*?)_(?![\w])/g, "$1<em>$2</em>");

  return text.replace(/\u0000(\d+)\u0000/g, (_all, index: string) => tokens[Number(index)]);
}

// ---------------------------------------------------------------------------
// Blocks

const HEADING = /^(#{1,6})\s+(.*?)\s*#*\s*$/;
const RULE = /^(?:-{3,}|\*{3,}|_{3,})\s*$/;
const BULLET = /^(\s*)([-*+])\s+(.*)$/;
const ORDERED = /^(\s*)(\d+)[.)]\s+(.*)$/;
const TABLE_DIVIDER = /^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$/;

function indentOf(line: string): number {
  return /^ */.exec(line)![0].length;
}

function isTableStart(lines: string[], index: number): boolean {
  return lines[index].trim().startsWith("|") && index + 1 < lines.length && TABLE_DIVIDER.test(lines[index + 1]);
}

function startsBlock(lines: string[], index: number): boolean {
  const line = lines[index];
  return HEADING.test(line) || RULE.test(line) || BULLET.test(line) || ORDERED.test(line) || isTableStart(lines, index);
}

export function slugify(text: string): string {
  return text
    .toLowerCase()
    .normalize("NFKD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");
}

function splitRow(line: string): string[] {
  return line.trim().replace(/^\|/, "").replace(/\|$/, "").split("|").map((cell) => cell.trim());
}

interface Context {
  headings: Heading[];
  options: RenderOptions;
  slugs: Map<string, number>;
  title: string | null;
}

function renderBlocks(lines: string[], ctx: Context, tight = false): string {
  const out: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) {
      i++;
      continue;
    }

    const heading = HEADING.exec(line);
    if (heading) {
      const depth = heading[1].length;
      const text = heading[2];
      if (depth === 1 && ctx.title === null) {
        ctx.title = text;
        i++;
        continue; // The page renders the title itself.
      }
      const base = slugify(text) || "section";
      const seen = ctx.slugs.get(base) ?? 0;
      ctx.slugs.set(base, seen + 1);
      const id = seen ? `${base}-${seen + 1}` : base;
      ctx.headings.push({ depth, id, text });
      out.push(`<h${depth} id="${id}">${renderInline(text, ctx.options)}</h${depth}>`);
      i++;
      continue;
    }

    if (RULE.test(line)) {
      out.push("<hr>");
      i++;
      continue;
    }

    if (isTableStart(lines, i)) {
      const head = splitRow(line);
      i += 2;
      const rows: string[][] = [];
      while (i < lines.length && lines[i].trim().startsWith("|")) rows.push(splitRow(lines[i++]));
      const th = head.map((cell) => `<th scope="col">${renderInline(cell, ctx.options)}</th>`).join("");
      const tbody = rows
        .map((row) => `<tr>${head.map((_h, c) => `<td>${renderInline(row[c] ?? "", ctx.options)}</td>`).join("")}</tr>`)
        .join("");
      out.push(`<div class="table-wrap"><table><thead><tr>${th}</tr></thead><tbody>${tbody}</tbody></table></div>`);
      continue;
    }

    const listMatch = BULLET.exec(line) ?? ORDERED.exec(line);
    if (listMatch) {
      const ordered = !BULLET.test(line);
      const pattern = ordered ? ORDERED : BULLET;
      const baseIndent = listMatch[1].length;
      const start = ordered ? Number(listMatch[2]) : 1;
      const items: string[][] = [];
      let loose = false;

      while (i < lines.length) {
        const item = pattern.exec(lines[i]);
        if (!item || item[1].length !== baseIndent) break;
        const contentIndent = lines[i].length - item[3].length;
        const body = [item[3]];
        i++;
        while (i < lines.length) {
          const next = lines[i];
          if (!next.trim()) {
            // A blank line ends the item unless indented content follows.
            const after = lines.slice(i + 1).find((l) => l.trim());
            if (after !== undefined && indentOf(after) >= contentIndent) {
              body.push("");
              loose = true;
              i++;
              continue;
            }
            break;
          }
          if (indentOf(next) <= baseIndent && (pattern.test(next) || startsBlock(lines, i))) break;
          // Continuation lines: drop up to contentIndent spaces.
          body.push(next.slice(Math.min(indentOf(next), contentIndent)));
          i++;
        }
        items.push(body);
        // Blank lines between items of the same list keep the list going.
        let j = i;
        while (j < lines.length && !lines[j].trim()) j++;
        const resumes = j < lines.length && pattern.exec(lines[j])?.[1].length === baseIndent;
        if (j > i && resumes) loose = true;
        if (resumes) i = j;
        else break;
      }

      const tag = ordered ? "ol" : "ul";
      const startAttr = ordered && start !== 1 ? ` start="${start}"` : "";
      const lis = items.map((body) => `<li>${renderBlocks(body, ctx, !loose)}</li>`).join("");
      out.push(`<${tag}${startAttr}>${lis}</${tag}>`);
      continue;
    }

    // Paragraph: until a blank line or the start of another block.
    const para: string[] = [line.trim()];
    i++;
    while (i < lines.length && lines[i].trim() && !startsBlock(lines, i)) para.push(lines[i++].trim());
    const html = renderInline(para.join(" "), ctx.options);
    out.push(tight ? html : `<p>${html}</p>`);
  }

  return out.join(tight ? "" : "\n");
}

/** Renders a whole document: front matter, conditionals, comments, Markdown. */
export function renderMarkdown(source: string, options: RenderOptions = {}): Rendered {
  const { body, frontMatter } = splitFrontMatter(source);
  // A comment or marker on a line of its own disappears with its line, so a
  // marker between two list items does not split the list.
  const unlined = body.replace(/^[ \t]*(<!--[\s\S]*?-->)[ \t]*\n/gm, "$1");
  const cleaned = stripComments(applyConditionals(unlined, options.flags))
    // Lines left holding only whitespace after a comment was removed.
    .replace(/^[ \t]+$/gm, "");
  const ctx: Context = { headings: [], options, slugs: new Map(), title: null };
  const html = renderBlocks(cleaned.split("\n").map((l) => l.replace(/\s+$/, "")), ctx);
  return { frontMatter, headings: ctx.headings, html, title: ctx.title };
}
