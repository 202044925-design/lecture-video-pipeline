import os, sys, json, glob, argparse, time, re, subprocess

# 模型缓存与国内镜像，必须在 import faster_whisper 之前设置
if os.environ.get("LP_HF_HOME"):
    os.environ.setdefault("HF_HOME", os.environ["LP_HF_HOME"])
os.environ.setdefault("HF_ENDPOINT", "https://hf-mirror.com")
os.environ.setdefault("HF_HUB_DISABLE_XET", "1")
os.environ.setdefault("HF_HUB_DISABLE_SYMLINKS_WARNING", "1")

import numpy as np
import av
from faster_whisper import WhisperModel
import imageio_ffmpeg

SRC = None   # 由 --src 指定，没有默认课程
OUT = None   # 由 --out 指定
FFMPEG = os.environ.get("LP_FFMPEG") or imageio_ffmpeg.get_ffmpeg_exe()

# 2026-12-03 改为可传参：任何课程都能用，SRC/OUT 只是本项目的默认值。
# 同理，整讲空教室的那一讲用 --skip <序号> 排除。


def num(f):
    m = re.match(r'(\d+)', os.path.basename(f))
    return int(m.group(1)) if m else -1


def list_files(stage_dir):
    out = {}
    for f in glob.glob(os.path.join(stage_dir, '*')):
        if f.lower().endswith(('.ts', '.mp4')):
            out[num(f)] = f
    return out


def probe_duration(path):
    try:
        c = av.open(path)
        d = c.duration / 1e6 if c.duration else -1
        c.close()
        return d
    except Exception:
        return -1


def extract_pcm(src, max_secs=None):
    """ffmpeg 原生解码 -> 16kHz 单声道 s16le raw PCM 到管道，转 float32 numpy（绕过 PyAV 解码）。"""
    cmd = [FFMPEG, "-hide_banner", "-loglevel", "error", "-i", src]
    if max_secs:
        cmd += ["-t", str(max_secs)]
    cmd += ["-ar", "16000", "-ac", "1", "-f", "s16le", "-"]
    p = subprocess.run(cmd, capture_output=True, check=True)
    arr = np.frombuffer(p.stdout, dtype=np.int16).astype(np.float32) / 32768.0
    return arr


def save_json(outp, dur, model_tag, subs, status="local-whisper"):
    result = {
        "duration": round(dur, 3),
        "status": status,
        "model": model_tag,
        "subtitles": subs,
    }
    with open(outp, 'w', encoding='utf-8') as w:
        json.dump(result, w, ensure_ascii=False, indent=2)


def done_ok(outp):
    """只有"覆盖率够"才算转完。中途被杀会留下半截 JSON，不能当完成跳过。
    0.9 是全流程统一口径：转写.ps1 的验收、progress.ps1 的上色都用这个数。"""
    try:
        with open(outp, encoding='utf-8') as f:
            o = json.load(f)
        if o.get('status') == 'no-audio':   # 已判定整讲无音轨，重转也没用，别反复烧 CPU
            return True
        subs = o.get('subtitles') or []
        dur = o.get('duration') or 0
        if not subs or dur <= 0:
            return False
        return subs[-1]['end_time'] / dur >= 0.9
    except Exception:
        return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--model', default=os.environ.get("LP_MODEL") or "medium",
                    help='模型名或目录：低=small / 中=medium / 高=large-v3')
    ap.add_argument('--src', default=SRC, help='成片目录')
    ap.add_argument('--out', default=OUT, help='逐字稿输出目录')
    ap.add_argument('--skip', type=int, nargs='*', default=[], help='要跳过的讲次编号，如 --skip 6')
    ap.add_argument('--targets', type=int, nargs='*')
    ap.add_argument('--force', action='store_true')
    ap.add_argument('--max-secs', type=float, default=0)
    ap.add_argument('--beam-size', type=int, default=1)
    ap.add_argument('--flush-every', type=int, default=10)
    ap.add_argument('--prompt', default='', help='领域提示词，换课程时传入，留空则用通用提示')
    ap.add_argument('--exclude-files', nargs='*', default=[],
                    help='不参与转写的文件名（v2.11：时长不足 97% 的残片，由 转写.ps1 判片后传入）')
    args = ap.parse_args()

    files = list_files(args.src)
    # 同一讲既有 .mp4 又有 .ts 残片时，list_files 只留一个；这里再按判片结果剔掉残片
    excl = set(os.path.basename(x) for x in (args.exclude_files or []))
    if excl:
        files = {k: v for k, v in files.items() if os.path.basename(v) not in excl}
        print(f'excluded fragments: {len(excl)}', flush=True)
    if not files:
        print(f'no mp4/ts found in {args.src}', flush=True)
        return
    os.makedirs(args.out, exist_ok=True)
    targets = args.targets or sorted(files.keys())
    skip = set(args.skip)
    targets = [t for t in targets if t not in skip]

    pending = []
    for t in targets:
        if t not in files:
            continue
        path = files[t]
        stem = os.path.splitext(os.path.basename(path))[0]
        outp = os.path.join(args.out, f"{stem}_字幕备份.json")
        if os.path.exists(outp) and not args.force and done_ok(outp):
            print(f"[{t}] exists, skip: {outp}", flush=True)
            continue
        if os.path.exists(outp) and not args.force:
            print(f"[{t}] 已有 JSON 不完整（覆盖率不足），重新转写: {outp}", flush=True)
        pending.append((t, path, outp))

    if not pending:
        print("no pending transcripts; Whisper model not loaded.", flush=True)
        return

    model_tag = os.path.basename(os.path.normpath(args.model))
    print(f"loading model {args.model} (cpu int8, threads={os.cpu_count()}) ...", flush=True)
    t0 = time.time()
    model = WhisperModel(args.model, device='cpu', compute_type='int8', cpu_threads=os.cpu_count())
    print(f"model ready in {time.time() - t0:.1f}s", flush=True)

    prompt = args.prompt.strip()

    for t, path, outp in pending:
        base = os.path.basename(path)
        dur = probe_duration(path)
        print(f"[{t}] extracting {base} dur={dur/60:.1f}min", flush=True)
        td = time.time()
        audio = extract_pcm(path, max_secs=args.max_secs or None)
        print(f"[{t}] pcm {len(audio)/16000:.1f}s ready in {time.time()-td:.1f}s, transcribing...", flush=True)

        ts = time.time()
        # 解码参数说明（v2.0）：
        #   temperature 阶梯：0 失败才升温，避免整段被随机采样带偏；
        #   repetition_penalty 轻微加压，抑制长音频复读；
        #   speech_pad_ms 给首尾音节留余量，减少"吞字"；
        #   hotwords + initial_prompt 同时喂术语，专有名词命中率明显高于只喂 prompt；
        #   旧版 faster-whisper 没有 hotwords 参数，捕获 TypeError 后自动退回。
        kw = dict(
            language='zh', beam_size=args.beam_size,
            vad_filter=True, condition_on_previous_text=False,
            initial_prompt=prompt or None,
            temperature=[0.0, 0.2, 0.4, 0.6, 0.8],
            repetition_penalty=1.05,
            no_speech_threshold=0.6,
            log_prob_threshold=-1.0,
            compression_ratio_threshold=2.4,
            vad_parameters=dict(min_silence_duration_ms=500, speech_pad_ms=300, min_speech_duration_ms=200))
        if prompt:
            kw['hotwords'] = prompt
        try:
            segments, info = model.transcribe(audio, **kw)
        except TypeError:
            kw.pop('hotwords', None)
            segments, info = model.transcribe(audio, **kw)
        subs = []
        for seg in segments:
            txt = (seg.text or '').strip()
            if not txt:
                continue
            subs.append({
                "start_time": round(seg.start, 2),
                "end_time": round(seg.end, 2),
                "subtitle_text": txt,
            })
            if len(subs) % args.flush_every == 0:
                save_json(outp, dur, model_tag, subs)
                print(f"[{t}] progress {len(subs)} segments, {time.time()-ts:.1f}s", flush=True)
        final_status = "local-whisper" if subs else "no-audio"
        save_json(outp, dur, model_tag, subs, status=final_status)
        print(f"[{t}] done {len(subs)} segments, {time.time()-ts:.1f}s -> {outp}", flush=True)
        if not subs:
            print(f"[{t}] 警告：整讲 0 段，已标记 no-audio。先测音量确认是否录制无音轨，别直接重转。", flush=True)


if __name__ == '__main__':
    main()
