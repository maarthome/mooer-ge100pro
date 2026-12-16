#!/usr/bin/env python3
"""Identify a neural amp model file, and convert it between dialects.

Three JSON dialects share the .json/.aidax extensions and are not interchangeable:

  trainer   {"model_data": ..., "state_dict": ...}   PyTorch export from
            Automated-GuitarAmpModelling. What AIDA-X and ToobAmp load.
  rtneural  {"in_shape": ..., "layers": [...]}       Keras-style layer list.
            What RTNeural's parser reads -- so what Ratatouille and
            NeuralRack can actually open.
  nam       {"architecture": ..., "weights": [...]}  Neural Amp Modeler.

Ratatouille hands .json and .aidax straight to RTNeural's parser and swallows
the exception, so a trainer-dialect file fails silently: no error, no sound
change. That is the usual reason a model "does not load".

    neural_model_tool.py                        every .json here -> Json_Converted/
    neural_model_tool.py batch [DIR]            the same, with options
    neural_model_tool.py identify DIR_OR_FILE...
    neural_model_tool.py convert --to rtneural IN.json [-o OUT.aidax]
    neural_model_tool.py convert --to nam IN.json [-o OUT.nam]
    neural_model_tool.py selftest IN.json

A skip connection cannot be represented in either target dialect: the model's
dry path is lost and it will sound different. Conversion of such a model needs
--force, and says so.
"""

import argparse
import json
import os
import sys

GATES = 4


def dialect(doc):
    if not isinstance(doc, dict):
        return "unknown"
    if "state_dict" in doc and "model_data" in doc:
        return "trainer"
    if "layers" in doc and "in_shape" in doc:
        return "rtneural"
    if "architecture" in doc and "weights" in doc:
        return "nam"
    return "unknown"


def load(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def describe(path):
    try:
        doc = load(path)
    except (OSError, ValueError) as exc:
        return "unreadable", str(exc)
    kind = dialect(doc)
    if kind == "trainer":
        md = doc.get("model_data", {})
        detail = (f"{md.get('unit_type','?')} x{md.get('num_layers','?')} "
                  f"hidden={md.get('hidden_size','?')} skip={md.get('skip','?')}")
    elif kind == "rtneural":
        detail = " -> ".join(str(l.get("type")) for l in doc.get("layers", []))
    elif kind == "nam":
        cfg = doc.get("config", {})
        arch = str(doc.get("architecture"))
        if "hidden_size" in cfg:                      # LSTM
            detail = f"{arch} hidden={cfg['hidden_size']} layers={cfg.get('num_layers','?')}"
        elif isinstance(cfg.get("layers_configs"), list):   # WaveNet
            blocks = cfg["layers_configs"]
            chans = "+".join(str(b.get("channels", "?")) for b in blocks)
            dil = sum(len(b.get("dilations", [])) for b in blocks)
            detail = f"{arch} channels={chans} dilations={dil}"
        else:
            detail = arch
        rate = doc.get("sample_rate") or doc.get("metadata", {}).get("sample_rate")
        if rate:
            detail += f" @{int(rate)}"
    else:
        detail = ", ".join(list(doc)[:4]) if isinstance(doc, dict) else "?"
    return kind, detail


def _weights(doc):
    """(W_ih, W_hh, bias, head_w, head_b, meta) from a trainer-dialect model."""
    md = doc["model_data"]
    sd = doc["state_dict"]
    hidden = int(md["hidden_size"])
    in_size = int(md.get("input_size", 1))
    if int(md.get("num_layers", 1)) != 1:
        raise ValueError("only single-layer models are handled")
    if str(md.get("unit_type", "LSTM")).upper() != "LSTM":
        raise ValueError(f"unit_type {md.get('unit_type')} is not handled")

    w_ih = sd["rec.weight_ih_l0"]          # (4H, in)
    w_hh = sd["rec.weight_hh_l0"]          # (4H, H)
    b_ih = [row[0] if isinstance(row, list) else row for row in sd["rec.bias_ih_l0"]]
    b_hh = [row[0] if isinstance(row, list) else row for row in sd["rec.bias_hh_l0"]]
    head_w = sd["lin.weight"][0]           # (H,)
    head_b = sd["lin.bias"]
    head_b = head_b[0][0] if isinstance(head_b[0], list) else head_b[0]

    if len(w_ih) != GATES * hidden or len(w_hh) != GATES * hidden:
        raise ValueError("weight shapes disagree with hidden_size")
    bias = [i + h for i, h in zip(b_ih, b_hh)]
    return w_ih, w_hh, bias, head_w, head_b, md, hidden, in_size


def to_rtneural(doc, force):
    """Keras-style layer list. PyTorch stores (out, in); Keras wants (in, out)."""
    w_ih, w_hh, bias, head_w, head_b, md, hidden, in_size = _weights(doc)
    skip = int(md.get("skip", 0))
    if skip and not force:
        raise ValueError("model has skip=1; stock RTNeural has no skip layer, so the "
                         "dry path is dropped unless the plugin reads the \"skip\" key "
                         "this writes. Re-run with --force.")

    kernel = [[w_ih[g][i] for g in range(GATES * hidden)] for i in range(in_size)]
    recurrent = [[w_hh[g][h] for g in range(GATES * hidden)] for h in range(hidden)]
    out = {
        "in_shape": [None, in_size],
        # RTNeural's parser reads in_shape and layers and ignores the rest, so
        # this rides along for a plugin that knows to add the dry path back.
        "skip": skip,
        "layers": [
            {"type": "lstm", "activation": "", "shape": [None, hidden],
             "weights": [kernel, recurrent, bias]},
            {"type": "dense", "activation": "", "shape": [None, 1],
             "weights": [[[w] for w in head_w], [head_b]]},
        ],
    }
    if "metadata" in doc:
        out["metadata"] = doc["metadata"]
    return out, skip


def to_nam(doc, force):
    """NAM's LSTM: one flat array, [W_ih|W_hh] row-major, bias, h0, c0, head."""
    w_ih, w_hh, bias, head_w, head_b, md, hidden, in_size = _weights(doc)
    skip = int(md.get("skip", 0))
    if skip and not force:
        raise ValueError("model has skip=1; NAM's LSTM has no skip path either. "
                         "Re-run with --force to accept that.")

    flat = []
    for g in range(GATES * hidden):
        flat.extend(w_ih[g])
        flat.extend(w_hh[g])
    flat.extend(bias)
    flat.extend([0.0] * hidden)   # initial hidden
    flat.extend([0.0] * hidden)   # initial cell
    flat.extend(head_w)
    flat.append(head_b)
    return {
        "version": "0.5.2",
        "architecture": "LSTM",
        "config": {"input_size": in_size, "hidden_size": hidden,
                   "num_layers": 1, "head_size": 1},
        "weights": flat,
        "metadata": {"converted_by": "neural_model_tool.py"},
    }, skip


def _forward_reference(doc, xs):
    """The PyTorch model, by hand, as the ground truth for the self-test."""
    import math
    w_ih, w_hh, bias, head_w, head_b, md, hidden, _ = _weights(doc)
    skip = int(md.get("skip", 0))
    sig = lambda v: 1.0 / (1.0 + math.exp(-v))
    h = [0.0] * hidden
    c = [0.0] * hidden
    ys = []
    for x in xs:
        g = [sum(w_ih[r][k] * x for k in range(1)) +
             sum(w_hh[r][k] * h[k] for k in range(hidden)) + bias[r]
             for r in range(GATES * hidden)]
        i = [sig(g[k]) for k in range(hidden)]
        f = [sig(g[hidden + k]) for k in range(hidden)]
        gg = [math.tanh(g[2 * hidden + k]) for k in range(hidden)]
        o = [sig(g[3 * hidden + k]) for k in range(hidden)]
        c = [f[k] * c[k] + i[k] * gg[k] for k in range(hidden)]
        h = [o[k] * math.tanh(c[k]) for k in range(hidden)]
        y = sum(head_w[k] * h[k] for k in range(hidden)) + head_b
        ys.append(y + (x if skip else 0.0))
    return ys


def _forward_rtneural(model, xs):
    """Keras semantics over the converted arrays - what RTNeural will do."""
    import math
    lstm, dense = model["layers"]
    kernel, recurrent, bias = lstm["weights"]
    hidden = lstm["shape"][1]
    sig = lambda v: 1.0 / (1.0 + math.exp(-v))
    h = [0.0] * hidden
    c = [0.0] * hidden
    ys = []
    for x in xs:
        g = [kernel[0][r] * x + sum(recurrent[k][r] * h[k] for k in range(hidden)) + bias[r]
             for r in range(GATES * hidden)]
        i = [sig(g[k]) for k in range(hidden)]
        f = [sig(g[hidden + k]) for k in range(hidden)]
        gg = [math.tanh(g[2 * hidden + k]) for k in range(hidden)]
        o = [sig(g[3 * hidden + k]) for k in range(hidden)]
        c = [f[k] * c[k] + i[k] * gg[k] for k in range(hidden)]
        h = [o[k] * math.tanh(c[k]) for k in range(hidden)]
        ys.append(sum(dense["weights"][0][k][0] * h[k] for k in range(hidden))
                  + dense["weights"][1][0])
    return ys


def selftest(path):
    doc = load(path)
    if dialect(doc) != "trainer":
        print(f"{path}: not a trainer-dialect file, nothing to check")
        return 0
    model, skip = to_rtneural(doc, force=True)
    xs = [0.0, 0.3, -0.7, 0.9, -0.2, 0.55, -0.95, 0.1, 0.0, -0.4]
    ref = _forward_reference(doc, xs)
    got = _forward_rtneural(model, xs)
    dry = [r - (x if skip else 0.0) for r, x in zip(ref, xs)]
    worst = max(abs(a - b) for a, b in zip(dry, got))
    print(f"{os.path.basename(path)}: worst difference over {len(xs)} samples = {worst:.2e}")
    if skip:
        print("  (compared against the wet path only; this model's skip=1 dry path"
              " cannot be carried into RTNeural)")
    ok = worst < 1e-9
    print("  weights line up" if ok else "  MISMATCH - do not use the conversion")
    return 0 if ok else 1


def walk(targets):
    for target in targets:
        if os.path.isdir(target):
            for root, _, names in os.walk(target):
                for name in sorted(names):
                    if name.lower().endswith((".json", ".aidax", ".nam")):
                        yield os.path.join(root, name)
        else:
            yield target


def cmd_identify(args):
    counts = {}
    for path in walk(args.targets):
        kind, detail = describe(path)
        counts[kind] = counts.get(kind, 0) + 1
        if not args.quiet:
            print(f"{kind:9} {detail:38} {path}")
    print("\n" + "  ".join(f"{k}={v}" for k, v in sorted(counts.items())))
    if counts.get("trainer"):
        print("\ntrainer-dialect files will not load in Ratatouille or NeuralRack;"
              " convert them with --to rtneural")
    return 0


def cmd_batch(args):
    """Convert every trainer-dialect .json in a directory into a subfolder.

    Each file is reported by full path, in and out, so the pairing is never in
    doubt when the names are long and similar.
    """
    src = os.path.abspath(args.directory)
    dst = os.path.join(src, args.into)
    names = sorted(n for n in os.listdir(src) if n.lower().endswith(".json"))
    if not names:
        print(f"no .json files in {src}")
        return 0

    ext = ".aidax" if args.to == "rtneural" else ".nam"
    builder = to_rtneural if args.to == "rtneural" else to_nam
    done = skipped = failed = 0
    needs_force = False

    print(f"scanning {src}\n")
    for name in names:
        path = os.path.join(src, name)
        dest = os.path.join(dst, os.path.splitext(name)[0] + ext)
        print(f"in  : {path}")

        try:
            doc = load(path)
        except (OSError, ValueError) as exc:
            print(f"skip: unreadable ({exc})\n")
            failed += 1
            continue
        kind = dialect(doc)
        if kind != "trainer":
            print(f"skip: {kind} dialect, nothing to convert\n")
            skipped += 1
            continue
        if os.path.exists(dest) and not args.overwrite:
            print(f"skip: output exists, use --overwrite\n      {dest}\n")
            skipped += 1
            continue
        try:
            out, skip = builder(doc, args.force)
        except ValueError as exc:
            needs_force = needs_force or "skip=1" in str(exc)
            print(f"skip: {str(exc).split(';')[0]}\n")
            skipped += 1
            continue
        if selftest_quiet(doc) is False:
            print("skip: weights did not check out, NOT converted\n")
            failed += 1
            continue

        os.makedirs(dst, exist_ok=True)
        with open(dest, "w", encoding="utf-8") as handle:
            json.dump(out, handle)
        done += 1
        print(f"out : {dest}" + ("   (skip path dropped)" if skip else "") + "\n")

    print(f"{done} converted, {skipped} skipped, {failed} failed")
    if done:
        print(f"output directory: {dst}")
    if needs_force:
        print("re-run with --force to convert the ones with a skip connection")
    return 1 if failed else 0


def selftest_quiet(doc):
    """True/False/None - the numeric check, without printing."""
    try:
        model, skip = to_rtneural(doc, force=True)
    except ValueError:
        return None
    xs = [0.0, 0.3, -0.7, 0.9, -0.2, 0.55, -0.95, 0.1, 0.0, -0.4]
    ref = _forward_reference(doc, xs)
    got = _forward_rtneural(model, xs)
    dry = [r - (x if skip else 0.0) for r, x in zip(ref, xs)]
    return max(abs(a - b) for a, b in zip(dry, got)) < 1e-9


def cmd_convert(args):
    doc = load(args.source)
    kind = dialect(doc)
    if kind != "trainer":
        print(f"{args.source} is {kind} dialect, not trainer; nothing to convert",
              file=sys.stderr)
        return 2
    builder = to_rtneural if args.to == "rtneural" else to_nam
    try:
        out, skip = builder(doc, args.force)
    except ValueError as exc:
        print(f"{args.source}: {exc}", file=sys.stderr)
        return 2
    ext = ".aidax" if args.to == "rtneural" else ".nam"
    dest = args.output or os.path.splitext(args.source)[0] + ext
    if os.path.exists(dest) and not args.overwrite:
        print(f"{dest} exists; pass --overwrite to replace it", file=sys.stderr)
        return 2
    with open(dest, "w", encoding="utf-8") as handle:
        json.dump(out, handle)
    note = "  (skip path dropped - this will sound different)" if skip else ""
    print(f"wrote {dest}{note}")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="cmd")

    ident = sub.add_parser("identify", help="report the dialect of files or a tree")
    ident.add_argument("targets", nargs="+")
    ident.add_argument("-q", "--quiet", action="store_true", help="totals only")
    ident.set_defaults(func=cmd_identify)

    conv = sub.add_parser("convert", help="trainer dialect -> rtneural or nam")
    conv.add_argument("source")
    conv.add_argument("--to", choices=("rtneural", "nam"), required=True)
    conv.add_argument("-o", "--output")
    conv.add_argument("--force", action="store_true",
                      help="convert even when the skip path would be lost")
    conv.add_argument("--overwrite", action="store_true",
                      help="replace an existing output file")
    conv.set_defaults(func=cmd_convert)

    batch = sub.add_parser("batch", help="convert every .json here into a subfolder")
    batch.add_argument("directory", nargs="?", default=".")
    batch.add_argument("--into", default="Json_Converted", help="output subfolder")
    batch.add_argument("--to", choices=("rtneural", "nam"), default="rtneural")
    batch.add_argument("--force", action="store_true",
                       help="convert even when the skip path would be lost")
    batch.add_argument("--overwrite", action="store_true")
    batch.set_defaults(func=cmd_batch)

    test = sub.add_parser("selftest", help="check the converted weights numerically")
    test.add_argument("source")
    test.set_defaults(func=lambda a: selftest(a.source))

    args = parser.parse_args()
    if args.cmd is None:
        # Bare run: convert this directory. Models with a skip connection are
        # converted too -- refusing by default would make the bare form do
        # nothing at all for the files people actually have.
        args = argparse.Namespace(directory=".", into="Json_Converted", to="rtneural",
                                  force=True, overwrite=False)
        return cmd_batch(args)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
