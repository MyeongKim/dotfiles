#!/usr/bin/env node
/**
 * pi-tts — speak text from stdin (or argv) with local Kokoro-82M.
 *
 *   tmux save-buffer - | say.mjs          # speak tmux selection
 *   say.mjs "hello"                       # speak a literal string
 *   echo "hi" | say.mjs --no-play         # synth only, print wav path
 *
 * Config: ~/.pi/tts/config.json { voice, speed, dtype, maxChars }
 * Model: onnx-community/Kokoro-82M-v1.0-ONNX, cached in ~/.cache/huggingface/hub
 */
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);
const CONFIG_PATH = join(process.env.HOME ?? "~", ".pi", "tts", "config.json");
const DEFAULT_CONFIG = { voice: "af_heart", speed: 1.0, dtype: "q4", maxChars: 4000 };
const MAX_CHUNK = 400; // Kokoro degrades on long inputs

function loadConfig() {
  try {
    return { ...DEFAULT_CONFIG, ...JSON.parse(readFileSync(CONFIG_PATH, "utf8")) };
  } catch {
    return DEFAULT_CONFIG;
  }
}

function readStdin() {
  if (process.stdin.isTTY) return "";
  try {
    return readFileSync(0, "utf8");
  } catch {
    return "";
  }
}

/** Strip things that sound terrible when read aloud. */
export function cleanForSpeech(raw) {
  let text = raw
    .replace(/\r/g, "")
    .replace(/```[\s\S]*?```/g, " ") // fenced code
    .replace(/`([^`]*)`/g, "$1") // inline code
    .replace(/!\[[^\]]*\]\([^)]*\)/g, " ") // images
    .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1") // links -> label
    .replace(/^\s{0,3}#{1,6}\s+/gm, "") // headings
    .replace(/^\s*>+\s?/gm, "") // blockquotes
    .replace(/^\s*[-*+]\s+/gm, " ") // bullets
    .replace(/^\s*\d+[.)]\s+/gm, " ") // ordered lists
    .replace(/\|/g, " ") // tables
    .replace(/[*_~]{1,3}/g, "") // emphasis
    .replace(/<!--[\s\S]*?-->/g, " ") // html comments
    .replace(/<\/?[a-zA-Z][^>]*>/g, " ") // tags
    .replace(/[ \t]+/g, " ")
    .replace(/\n{3,}/g, "\n\n")
    .trim();

  // Drop decorative/box-drawing noise lines.
  text = text
    .split("\n")
    .filter((line) => line.replace(/[─━═│┃┌┐└┘├┤┬┴┼╭╮╰╯▁▔]/g, "").trim().length > 0)
    .join("\n");

  return text.replace(/\n+/g, " ").replace(/\s{2,}/g, " ").trim();
}

/** Split clean text into TTS-sized chunks on sentence-ish boundaries. */
export function chunkText(text, max = MAX_CHUNK) {
  const chunks = [];
  let buf = "";
  const push = () => {
    if (buf.trim()) chunks.push(buf.trim());
    buf = "";
  };
  for (const sentence of text.split(/(?<=[.!?。！？:;])\s+/)) {
    if (sentence.length > max) {
      push();
      for (let i = 0; i < sentence.length; i += max) chunks.push(sentence.slice(i, i + max).trim());
      continue;
    }
    if ((buf + " " + sentence).trim().length > max) push();
    buf = `${buf} ${sentence}`;
  }
  push();
  return chunks;
}

function concatFloat32(parts, samplingRate) {
  const total = parts.reduce((n, p) => n + p.length, 0);
  const out = new Float32Array(total);
  let offset = 0;
  for (const p of parts) {
    out.set(p, offset);
    offset += p.length;
  }
  return { audio: out, sampling_rate: samplingRate };
}

function wavFromFloat32(samples, sampleRate) {
  const buf = Buffer.alloc(44 + samples.length * 2);
  buf.write("RIFF", 0);
  buf.writeUInt32LE(36 + samples.length * 2, 4);
  buf.write("WAVE", 8);
  buf.write("fmt ", 12);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(1, 22);
  buf.writeUInt32LE(sampleRate, 24);
  buf.writeUInt32LE(sampleRate * 2, 28);
  buf.writeUInt16LE(2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write("data", 36);
  buf.writeUInt32LE(samples.length * 2, 40);
  for (let i = 0; i < samples.length; i += 1) {
    const s = Math.max(-1, Math.min(1, samples[i] ?? 0));
    buf.writeInt16LE(Math.round(s * 0x7fff), 44 + i * 2);
  }
  return buf;
}

async function main() {
  const args = process.argv.slice(2);
  const noPlay = args.includes("--no-play");
  const literal = args.filter((a) => !a.startsWith("--")).join(" ").trim();
  const config = loadConfig();

  const raw = literal || readStdin();
  if (!raw.trim()) {
    process.stderr.write("pi-tts: nothing to speak\n");
    process.exit(2);
  }

  let text = cleanForSpeech(raw);
  if (text.length > config.maxChars) {
    text = `${text.slice(0, config.maxChars)} …`;
  }
  const chunks = chunkText(text);
  if (chunks.length === 0) process.exit(0);

  const { KokoroTTS } = await import("kokoro-js");
  const tts = await KokoroTTS.from_pretrained("onnx-community/Kokoro-82M-v1.0-ONNX", {
    dtype: config.dtype ?? "q4",
    device: "cpu",
  });

  const parts = [];
  let sampleRate = 24000;
  for (const chunk of chunks) {
    const out = await tts.generate(chunk, { voice: config.voice, speed: config.speed });
    sampleRate = out.sampling_rate ?? sampleRate;
    parts.push(out.audio);
  }

  const merged = concatFloat32(parts, sampleRate);
  const dir = mkdtempSync(join(tmpdir(), "pi-tts-"));
  const wavPath = join(dir, "speech.wav");
  writeFileSync(wavPath, wavFromFloat32(merged.audio, merged.sampling_rate));

  if (noPlay) {
    process.stdout.write(`${wavPath}\n`);
    return;
  }

  try {
    await execFileAsync("/usr/bin/afplay", [wavPath]);
  } finally {
    try {
      rmSync(dir, { recursive: true, force: true });
    } catch {}
  }
}

main().catch((error) => {
  process.stderr.write(`pi-tts: ${error?.message ?? error}\n`);
  process.exit(1);
});
