// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Turning the math model's token ids back into LaTeX. The model's tokenizer
 * is a byte-level BPE (tokenizer.json, as Hugging Face `tokenizers` writes
 * it): every byte is spelled as one printable character, so decoding is
 * "join the token strings, map each character back to its byte, read the
 * bytes as UTF-8". Only decoding is needed; the model never reads text.
 */

/** The parts of tokenizer.json decoding reads. */
export type TokenizerJson = {
  added_tokens?: { content: string; id: number; special?: boolean }[];
  model: { vocab: Record<string, number> };
};

/** GPT-2's byte ↔ printable-character table, reversed: character → byte. */
function byteDecoder(): Map<string, number> {
  const printable: number[] = [];
  for (let b = 33; b <= 126; b += 1) printable.push(b);
  for (let b = 161; b <= 172; b += 1) printable.push(b);
  for (let b = 174; b <= 255; b += 1) printable.push(b);
  const chars = [...printable];
  let extra = 0;
  for (let b = 0; b < 256; b += 1) {
    if (!printable.includes(b)) {
      printable.push(b);
      chars.push(256 + extra);
      extra += 1;
    }
  }
  const table = new Map<string, number>();
  printable.forEach((byte, index) => table.set(String.fromCodePoint(chars[index]), byte));
  return table;
}

export class MathTokenizer {
  private readonly tokens: string[] = [];
  private readonly special = new Set<number>();
  private readonly bytes = byteDecoder();

  constructor(json: TokenizerJson) {
    for (const [token, id] of Object.entries(json.model.vocab)) this.tokens[id] = token;
    for (const token of json.added_tokens ?? []) {
      this.tokens[token.id] = token.content;
      if (token.special) this.special.add(token.id);
    }
  }

  /** LaTeX for the ids, special tokens dropped, trimmed. */
  decode(ids: readonly number[]): string {
    const out: number[] = [];
    for (const id of ids) {
      if (this.special.has(id)) continue;
      const token = this.tokens[id];
      if (token === undefined) continue;
      for (const char of token) {
        const byte = this.bytes.get(char);
        if (byte !== undefined) out.push(byte);
      }
    }
    return tidyLatex(new TextDecoder().decode(new Uint8Array(out)));
  }
}

/**
 * The model spells LaTeX with a space between tokens (`x ^ { 2 }`). Keep a
 * space only where it separates a control word from a letter that follows
 * (`\alpha x`), so the source in the text box reads like hand-typed LaTeX.
 */
export function tidyLatex(source: string): string {
  let out = "";
  for (const piece of source.trim().split(/\s+/)) {
    if (!piece) continue;
    if (/\\[A-Za-z]+$/.test(out) && /^[A-Za-z]/.test(piece)) out += " ";
    out += piece;
  }
  return out;
}
