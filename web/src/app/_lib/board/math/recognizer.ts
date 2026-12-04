// SPDX-License-Identifier: AGPL-3.0-or-later

import type { InferenceSession, Tensor } from "onnxruntime-web";
import { MODEL_SIDE } from "./rasterize";
import { MathTokenizer, type TokenizerJson } from "./tokenizer";

/**
 * On-device handwritten-math recognition (spec §9.7, "Convert to math").
 *
 * The model is pix2text-mfr 1.5 (MIT): a DeiT encoder that reads the
 * picture and a TrOCR decoder that writes LaTeX tokens, as two ONNX files.
 * It runs in the browser with ONNX Runtime Web (WebAssembly). Nothing leaves
 * the device: the model and the runtime are static files the app serves
 * itself from /math/ (copied there by web/math-model.mjs), fetched the
 * first time someone converts and then kept by the browser cache.
 */

/** Model ids (generation_config.json). */
const START = 1;
const END = 2;
/** Longest formula, in tokens. */
const MAX_TOKENS = 256;

export type LoadProgress = (fraction: number) => void;

/** The engine-agnostic contract: a model input in, LaTeX out ("" = nothing read). */
export interface MathRecognizer {
  recognize(pixels: Float32Array, onProgress?: LoadProgress): Promise<string>;
}

type Ort = typeof import("onnxruntime-web");
type Loaded = { decoder: InferenceSession; encoder: InferenceSession; ort: Ort; tokenizer: MathTokenizer };

/** Fetch a file, reporting bytes received. */
async function fetchBytes(url: string, onBytes: (received: number) => void): Promise<Uint8Array> {
  const response = await fetch(url);
  if (!response.ok || !response.body) throw new Error(`math model: ${url} answered ${response.status}`);
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let received = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    received += value.length;
    onBytes(received);
  }
  const out = new Uint8Array(received);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.length;
  }
  return out;
}

/** The model files and their sizes, for the download progress. */
type Manifest = { files: Record<string, { bytes: number; sha256: string }>; model: string };

export class OnDeviceMathRecognizer implements MathRecognizer {
  private loading: Promise<Loaded> | null = null;

  /**
   * @param base where the model files are served (`/math/`)
   * @param loadOrt loads ONNX Runtime; the browser imports the copy served
   *   from `base`, so the bundler never sees it; tests pass the package.
   */
  constructor(
    private readonly base: string,
    private readonly loadOrt: () => Promise<Ort>,
    private readonly fetchFile: (url: string, onBytes: (n: number) => void) => Promise<Uint8Array> = fetchBytes
  ) {}

  /** Load the model once (concurrent callers share the download). */
  load(onProgress?: LoadProgress): Promise<Loaded> {
    this.loading ??= this.doLoad(onProgress).catch((error) => {
      this.loading = null;
      throw error;
    });
    return this.loading;
  }

  private async doLoad(onProgress?: LoadProgress): Promise<Loaded> {
    const manifest = JSON.parse(
      new TextDecoder().decode(await this.fetchFile(`${this.base}manifest.json`, () => {}))
    ) as Manifest;
    const names = ["encoder_model.onnx", "decoder_model.onnx", "tokenizer.json"];
    const total = names.reduce((sum, name) => sum + (manifest.files[name]?.bytes ?? 0), 0) || 1;
    const received = new Map<string, number>();
    const report = () => onProgress?.([...received.values()].reduce((a, b) => a + b, 0) / total);
    const [encoderBytes, decoderBytes, tokenizerBytes] = await Promise.all(
      names.map((name) =>
        this.fetchFile(`${this.base}${name}`, (n) => {
          received.set(name, n);
          report();
        })
      )
    );
    const ort = await this.loadOrt();
    const options: InferenceSession.SessionOptions = { executionProviders: ["wasm"], graphOptimizationLevel: "all" };
    const encoder = await ort.InferenceSession.create(encoderBytes, options);
    const decoder = await ort.InferenceSession.create(decoderBytes, options);
    const tokenizer = new MathTokenizer(JSON.parse(new TextDecoder().decode(tokenizerBytes)) as TokenizerJson);
    onProgress?.(1);
    return { decoder, encoder, ort, tokenizer };
  }

  async recognize(pixels: Float32Array, onProgress?: LoadProgress): Promise<string> {
    const { decoder, encoder, ort, tokenizer } = await this.load(onProgress);
    const input = new ort.Tensor("float32", pixels, [1, 3, MODEL_SIDE, MODEL_SIDE]);
    const encoded = (await encoder.run({ pixel_values: input })).last_hidden_state as Tensor;
    try {
      const ids = [START];
      while (ids.length <= MAX_TOKENS) {
        const inputIds = new ort.Tensor("int64", BigInt64Array.from(ids, BigInt), [1, ids.length]);
        const logits = (await decoder.run({ encoder_hidden_states: encoded, input_ids: inputIds })).logits as Tensor;
        const next = argmaxLast(logits);
        logits.dispose();
        inputIds.dispose();
        if (next === END) break;
        ids.push(next);
      }
      return tokenizer.decode(ids);
    } finally {
      encoded.dispose();
      input.dispose();
    }
  }
}

/** The most likely next token: argmax over the last position's logits. */
function argmaxLast(logits: Tensor): number {
  const [, length, vocab] = logits.dims;
  const data = logits.data as Float32Array;
  const offset = (length - 1) * vocab;
  let best = 0;
  for (let i = 1; i < vocab; i += 1) if (data[offset + i] > data[offset + best]) best = i;
  return best;
}

/** The browser's recognizer: model and runtime from /math/, runtime outside the bundle. */
let shared: OnDeviceMathRecognizer | null = null;
export function browserMathRecognizer(): OnDeviceMathRecognizer {
  shared ??= new OnDeviceMathRecognizer("/math/", async () => {
    const url = "/math/ort/ort.wasm.min.mjs";
    const ort = (await import(/* webpackIgnore: true */ url)) as Ort;
    ort.env.wasm.wasmPaths = "/math/ort/";
    // Threads need cross-origin isolation, which the app does not have.
    ort.env.wasm.numThreads = 1;
    return ort;
  });
  return shared;
}
