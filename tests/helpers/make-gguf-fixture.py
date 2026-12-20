#!/usr/bin/env python3
"""Write a metadata-only GGUF fixture for the header-parsing tests.

Why this exists: on 2026-09-16 __gguf_metadata was found reading
`phi3.rope.scaling.original_context_length` (4096, the LongRoPE *original* window)
instead of `phi3.context_length` (131072) — an unanchored `/context_length/` match with
a last-wins assignment.  It reported a 4096 window for a 131072-native model, which also
fed the autotune's ctx ceiling.  Nothing in the tree could catch it: GGUF metadata needs
no GPU, but there was no fixture to parse, so the only oracle was a real 4 GB card run.

A GGUF header is magic + version + tensor_count + kv_count, then counted
(key, type, value) triples; the parser walks that and never touches tensor data.  So a
fixture with zero tensors is sufficient, tiny, and text-free of binaries — generated at
test time rather than committed.

Usage: make-gguf-fixture.py <case> <out-path>
Cases: both-keys | rope-only | general-ctx | plain-ctx | no-ctx | junk-name |
       kv-geometry | kv-array | hybrid-kv | no-kv | kv-derived |
       kv-derived-nondivisible | kv-derived-array | kv-explicit-wins |
       layout-complete | layout-short | layout-split | glimmer-like |
       dotted-arch | nextn-block | big-template | embedding-pooling |
       embedding-pooling-late | chat-pooling-mention

A case may name a `tensors:` entry: block_count = the number of blk.<N>.attn_q.weight
tensors to write (so a census has something to count), plus any extra (name, type, dims)
rows.  The tensor table is written after the metadata exactly as llama.cpp's loader
expects to read it — name, n_dims, dims, ggml type, data offset — because that layout is
what `__gguf_metadata`'s census walk parses, and a fixture that aped it from memory
could not disagree with the parser (measured 2026-11-15 in ~/.openclaw).
"""

import struct
import sys

TYPE_U32 = 4
TYPE_I32 = 5
TYPE_U64 = 10
TYPE_STRING = 8
TYPE_ARRAY = 9
TYPE_F32 = 6
TYPE_BOOL = 7

# ggml tensor type ids the fixtures use: F32 = 0, F16 = 1.
GGML_F32 = 0
GGML_F16 = 1

CASES = {
    # The 2026-09-16 bug: the real window AND the rope-scaling original.  The parser
    # must return 131072, never 4096.
    "both-keys": [
        ("general.architecture", TYPE_STRING, "phi3"),
        ("general.name", TYPE_STRING, "Phi 3.5 Mini Instruct"),
        ("phi3.block_count", TYPE_U32, 32),
        ("phi3.context_length", TYPE_U32, 131072),
        ("phi3.rope.scaling.original_context_length", TYPE_U32, 4096),
    ],
    # Only the rope key.  Nothing here is a usable window, so the parser must fall back
    # to its own default rather than adopt 2048 — the distinction between "not found"
    # and "found the wrong one" is the whole point.
    "rope-only": [
        ("general.architecture", TYPE_STRING, "phi3"),
        ("phi3.block_count", TYPE_U32, 32),
        ("phi3.rope.scaling.original_context_length", TYPE_U32, 2048),
    ],
    # Some conversions write the window on `general` rather than the architecture.
    "general-ctx": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("general.context_length", TYPE_U32, 8192),
        ("llama.block_count", TYPE_U32, 28),
    ],
    "plain-ctx": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("qwen2.context_length", TYPE_U32, 32768),
        ("qwen2.block_count", TYPE_U32, 28),
    ],
    "no-ctx": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("llama.block_count", TYPE_U32, 24),
    ],
    # KV GEOMETRY (card bf92711c).  Qwen3-Coder-30B's shape: 48 layers, 4 KV heads, head
    # dim 128.  The autotune must price the KV cache from these three numbers rather than
    # the shape-agnostic n_layers*2.0 constant — 50.88 MiB/1k against the constant's 96.
    "kv-geometry": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("qwen2.block_count", TYPE_U32, 48),
        ("qwen2.context_length", TYPE_U32, 131072),
        ("qwen2.attention.head_count_kv", TYPE_U32, 4),
        ("qwen2.attention.key_length", TYPE_U32, 128),
    ],
    # The ARRAY form MoE architectures write (gpt-oss, Mixtral): head_count_kv as a
    # per-layer array.  The parser's array branch is what reads it; without that branch the
    # geometry reads as ABSENT on exactly the models whose KV cost is largest.
    "kv-array": [
        ("general.architecture", TYPE_STRING, "gpt-oss"),
        ("gpt-oss.block_count", TYPE_U32, 36),
        ("gpt-oss.context_length", TYPE_U32, 131072),
        ("gpt-oss.attention.head_count_kv", TYPE_ARRAY, [8, 8, 8, 8]),
        ("gpt-oss.attention.key_length", TYPE_U32, 128),
    ],
    # No key_length, but embedding_length/head_count present: llama.cpp
    # defaults head size to their quotient, so the parser must derive it.
    # Fixture values are explicit (1536/12=128, 28 layers, 2 KV heads — the
    # Dell model-10 shape); they assert the derivation, not that file's header.
    # The five counted fields and head_count_kv come FIRST, so an early break
    # before the derivation keys would reproduce the Dell clamp.
    "kv-derived": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("general.name", TYPE_STRING, "Derived Fixture"),
        ("general.file_type", TYPE_U32, 15),
        ("qwen2.block_count", TYPE_U32, 28),
        ("qwen2.context_length", TYPE_U32, 65536),
        ("qwen2.attention.head_count_kv", TYPE_U32, 2),
        ("qwen2.embedding_length", TYPE_U32, 1536),
        ("qwen2.attention.head_count", TYPE_U32, 12),
    ],
    # Non-divisible embedding/head_count: no honest head_dim, fallback stands.
    "kv-derived-nondivisible": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("qwen2.block_count", TYPE_U32, 28),
        ("qwen2.context_length", TYPE_U32, 65536),
        ("qwen2.attention.head_count_kv", TYPE_U32, 2),
        ("qwen2.embedding_length", TYPE_U32, 1530),
        ("qwen2.attention.head_count", TYPE_U32, 12),
    ],
    # Array forms of the derivation keys (1024/8=128).
    "kv-derived-array": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("qwen2.block_count", TYPE_U32, 28),
        ("qwen2.context_length", TYPE_U32, 65536),
        ("qwen2.attention.head_count_kv", TYPE_U32, 2),
        ("qwen2.embedding_length", TYPE_ARRAY, [1024]),
        ("qwen2.attention.head_count", TYPE_ARRAY, [8]),
    ],
    # Explicit key_length after the derivation keys outranks the quotient.
    "kv-explicit-wins": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("qwen2.block_count", TYPE_U32, 28),
        ("qwen2.context_length", TYPE_U32, 65536),
        ("qwen2.attention.head_count_kv", TYPE_U32, 2),
        ("qwen2.embedding_length", TYPE_U32, 1536),
        ("qwen2.attention.head_count", TYPE_U32, 12),
        ("qwen2.attention.key_length", TYPE_U32, 64),
    ],
    # A header with NO KV keys at all: the fallback direction.  The estimate must still
    # answer (the old constant) and the caller must be able to SAY it fell back.
    "no-kv": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("llama.block_count", TYPE_U32, 24),
        ("llama.context_length", TYPE_U32, 8192),
    ],
    # A GGUF whose own metadata carries a junk `general.name` — what Unsloth/HF merges
    # write into a file ("Unsloth_Gguf_Bs7Prgf5", "Hf Model", "Merged").  `model scan`
    # composes each registry row from these, so the scan tests need a fixture whose name
    # must NOT replace an operator-curated registry name (measured 2026-09-17).
    "junk-name": [
        ("general.architecture", TYPE_STRING, "qwen2"),
        ("general.name", TYPE_STRING, "Unsloth_Gguf_JunkFixture"),
        ("qwen2.context_length", TYPE_U32, 32768),
        ("qwen2.block_count", TYPE_U32, 28),
    ],
    # Hybrid SSM/attention MoE (Nemotron-H / LFM3 style): layer 0 is SSM with 0 KV heads
    # while later attention layers have 2 KV heads, and file_type=39 is NVFP4.
    "hybrid-kv": [
        ("general.architecture", TYPE_STRING, "nemotron_h_moe"),
        ("general.file_type", TYPE_U32, 39),
        ("nemotron_h_moe.block_count", TYPE_U32, 89),
        ("nemotron_h_moe.context_length", TYPE_U32, 131072),
        ("nemotron_h_moe.attention.head_count_kv", TYPE_ARRAY, [0, 0, 2, 0, 0, 2, 0, 0, 2, 0, 0, 2]),
        ("nemotron_h_moe.attention.key_length", TYPE_U32, 128),
    ],
    # LAYOUT CENSUS (2026-11-24).  Inkling-2-Mini's measured shape: five blocks declared,
    # five physical blocks present, one complete model.
    "layout-complete": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("llama.block_count", TYPE_U32, 5),
        ("llama.context_length", TYPE_U32, 8192),
    ],
    # The Inkling-2-Mini failure as measured: eight blocks DECLARED
    # (inkling2.block_count=48 over physical blocks 0..23, 24 -> 8 here), only five
    # carrying tensors.  A census reading block_count against the highest physical block
    # index must call this SHORT; the loader only ever said
    # "check_tensor_dims: tensor 'blk.5.attn_q.weight' not found".
    "layout-short": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("llama.block_count", TYPE_U32, 8),
        ("llama.context_length", TYPE_U32, 8192),
    ],
    # One shard of a split model: split.count > 1 with the declared blocks all present.
    # It is COMPLETE by the block census and still cannot load alone.
    "layout-split": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("llama.block_count", TYPE_U32, 5),
        ("llama.context_length", TYPE_U32, 8192),
        ("split.count", TYPE_U32, 3),
    ],

    # Muse Glimmer, captured from Wayne's real file 2026-12-20 (39 KV pairs,
    # in file order). The load-bearing fact is ORDER: context_length is KV
    # 33/39, after tokenizer.ggml.tokens (202048 strings), token_type
    # (202048 i32) and merges (439802 strings) — beyond 4 MiB, so every
    # fixed-window parser read GGUF unknown and the row scanned CTX 4k.
    # Array contents are synthetic; counts, key order, types and scalar
    # values are the captured header's. 52 blocks, pattern [1,1,1,0]x13 =
    # 39 SWA (window 2048) + 13 global, 2 KV heads, head_dim 128.
    "glimmer-like": [
        ("general.architecture", TYPE_STRING, "muse-glimmer"),
        ("muse-glimmer.block_count", TYPE_U32, 52),
        ("muse-glimmer.embedding_length", TYPE_U32, 6656),
        ("muse-glimmer.feed_forward_length", TYPE_U32, 19968),
        ("muse-glimmer.attention.head_count", TYPE_U32, 32),
        ("muse-glimmer.attention.head_count_kv", TYPE_U32, 2),
        ("muse-glimmer.rope.freq_base", TYPE_F32, 500000.0),
        ("muse-glimmer.rope.freq_base_swa", TYPE_F32, 500000.0),
        ("muse-glimmer.attention.layer_norm_rms_epsilon", TYPE_F32, 1e-5),
        ("muse-glimmer.attention.key_length", TYPE_U32, 128),
        ("muse-glimmer.attention.value_length", TYPE_U32, 128),
        ("general.file_type", TYPE_U32, 14),
        ("muse-glimmer.final_logit_softcapping", TYPE_F32, 20.0),
        ("muse-glimmer.logit_scale", TYPE_F32, 0.1961161345243454),
        ("muse-glimmer.attention.sliding_window", TYPE_U32, 2048),
        ("muse-glimmer.attention.sliding_window_pattern", TYPE_ARRAY,
         [1, 1, 1, 0] * 13),
        ("muse-glimmer.rope.dimension_count", TYPE_U32, 128),
        ("muse-glimmer.vocab_size", TYPE_U32, 202048),
        ("general.quantization_version", TYPE_U32, 2),
        ("tokenizer.ggml.model", TYPE_STRING, "gpt2"),
        ("tokenizer.ggml.pre", TYPE_STRING, "inkling2"),
        ("tokenizer.ggml.tokens", TYPE_ARRAY, ("str-array", 202048, "tok{}")),
        ("tokenizer.ggml.token_type", TYPE_ARRAY, ("i32-array", 202048, 1)),
        ("tokenizer.ggml.merges", TYPE_ARRAY, ("str-array", 439802, "merge{}")),
        ("tokenizer.ggml.bos_token_id", TYPE_U32, 200000),
        ("tokenizer.ggml.eos_token_id", TYPE_U32, 200001),
        ("tokenizer.ggml.padding_token_id", TYPE_U32, 200018),
        ("tokenizer.ggml.eot_token_id", TYPE_U32, 200008),
        ("tokenizer.ggml.add_bos_token", TYPE_BOOL, True),
        ("tokenizer.ggml.add_sep_token", TYPE_BOOL, False),
        ("tokenizer.ggml.add_eos_token", TYPE_BOOL, False),
        ("muse-glimmer.context_length", TYPE_U32, 1048576),
        ("tokenizer.chat_template", TYPE_STRING, "{%- set tools = tools | default(none) -%}"),
        ("general.sampling.temp", TYPE_F32, 1.0),
        ("general.sampling.top_p", TYPE_F32, 0.95),
        ("general.sampling.top_k", TYPE_I32, 64),
        ("general.name", TYPE_STRING, "Muse Glimmer 1.5 30B INT4 (Q4_K)"),
        ("general.basename", TYPE_STRING, "Muse-Glimmer-1.5"),
        ("general.description", TYPE_STRING,
         "Muse Glimmer 1.5 30B text model. INT4 quantization-aware-trained "
         "weights stored losslessly as Q4_K."),
    ],
    # Dotted architecture prefix: exact-arch matching must still find ctx.
    "dotted-arch": [
        ("general.architecture", TYPE_STRING, "muse.glimmer"),
        ("muse.glimmer.block_count", TYPE_U32, 52),
        ("muse.glimmer.context_length", TYPE_U32, 1048576),
        ("muse.glimmer.attention.head_count_kv", TYPE_U32, 2),
        ("muse.glimmer.attention.key_length", TYPE_U32, 128),
    ],
    # nextn draft-head block_count after the real one must not replace it,
    # and must not trip the early break before context_length is read.
    "nextn-block": [
        ("general.architecture", TYPE_STRING, "qwen4"),
        ("general.name", TYPE_STRING, "Nextn Fixture"),
        ("general.file_type", TYPE_U32, 15),
        ("qwen4.block_count", TYPE_U32, 48),
        ("qwen4.attention.head_count_kv", TYPE_U32, 4),
        ("qwen4.attention.key_length", TYPE_U32, 128),
        ("qwen4.nextn.block_count", TYPE_U32, 1),
        ("qwen4.context_length", TYPE_U32, 262144),
    ],
    # Embedding export with a CHAT arch (Qwen3-Embedding shape): arch `qwen3`,
    # distinguishable only by the pooling metadata it declares.
    "embedding-pooling": [
        ("general.architecture", TYPE_STRING, "qwen3"),
        ("qwen3.block_count", TYPE_U32, 28),
        ("qwen3.context_length", TYPE_U32, 32768),
        ("qwen3.pooling_type", TYPE_U32, 1),
    ],
    # The same pooling key written AFTER a >256 KiB value: the old classifier
    # substring-scanned a fixed 256 KiB window and read this as a chat model
    # (the Glimmer context_length bug class, in the embedding classifier).
    "embedding-pooling-late": [
        ("general.architecture", TYPE_STRING, "qwen3"),
        ("tokenizer.chat_template", TYPE_STRING, "x" * 300000),
        ("qwen3.block_count", TYPE_U32, 28),
        ("qwen3.pooling_type", TYPE_U32, 1),
    ],
    # A CHAT export whose template merely MENTIONS pooling_type inside the old
    # 256 KiB window: the substring scan read this as an embedding export and
    # skipped a real chat model.  No pooling key is declared.
    "chat-pooling-mention": [
        ("general.architecture", TYPE_STRING, "qwen3"),
        ("tokenizer.chat_template", TYPE_STRING, "{% if pooling_type is defined %}pooling_type{% endif %}"),
        ("qwen3.block_count", TYPE_U32, 28),
        ("qwen3.context_length", TYPE_U32, 32768),
    ],
    # A >256 KiB chat template ahead of the arch keys overflowed the old
    # header window; ctx/blocks after it must still parse.
    "big-template": [
        ("general.architecture", TYPE_STRING, "llama"),
        ("tokenizer.chat_template", TYPE_STRING, "x" * 300000),
        ("llama.block_count", TYPE_U32, 32),
        ("llama.context_length", TYPE_U32, 131072),
    ],
}

# How many physical blk.<N>.attn_q.weight tensors each layout case actually writes.
LAYOUT_TENSORS = {
    "layout-complete": 5,
    "layout-short": 5,
    "layout-split": 5,
}


def encode(key, vtype, value):
    key_b = key.encode()
    out = struct.pack("<Q", len(key_b)) + key_b + struct.pack("<I", vtype)
    if vtype == TYPE_STRING:
        val_b = value.encode()
        out += struct.pack("<Q", len(val_b)) + val_b
    elif vtype == TYPE_U32:
        out += struct.pack("<I", value)
    elif vtype == TYPE_I32:
        out += struct.pack("<i", value)
    elif vtype == TYPE_U64:
        out += struct.pack("<Q", value)
    elif vtype == TYPE_F32:
        out += struct.pack("<f", float(value))
    elif vtype == TYPE_BOOL:
        out += struct.pack("<B", 1 if value else 0)
    elif vtype == TYPE_ARRAY:
        # GGUF array: element type (u32), count (u64), then the elements.  The parser reads
        # element 0 for the KV geometry and skips the rest by element width.
        # A list of bools encodes as a BOOL array (sliding_window_pattern).
        # ("str-array", count, template) / ("i32-array", count, fill) generate
        # a tokenizer-scale array without listing hundreds of thousands of rows.
        if isinstance(value, tuple) and value[0] == "str-array":
            _, count, template = value
            out += struct.pack("<I", TYPE_STRING) + struct.pack("<Q", count)
            parts = []
            for i in range(count):
                raw = template.format(i, i).encode()
                parts.append(struct.pack("<Q", len(raw)) + raw)
            out += b"".join(parts)
        elif isinstance(value, tuple) and value[0] == "i32-array":
            _, count, fill = value
            out += struct.pack("<I", TYPE_I32) + struct.pack("<Q", count)
            out += struct.pack("<i", fill) * count
        elif value and isinstance(value[0], bool):
            out += struct.pack("<I", TYPE_BOOL) + struct.pack("<Q", len(value))
            out += bytes(1 if v else 0 for v in value)
        else:
            out += struct.pack("<I", TYPE_U32) + struct.pack("<Q", len(value))
            out += b"".join(struct.pack("<I", v) for v in value)
    else:
        raise ValueError(f"unsupported fixture type {vtype}")
    return out


def encode_tensor(name, dims, ggml_type, offset):
    """One tensor-table row, in the order llama.cpp's loader reads it."""
    name_b = name.encode()
    out = struct.pack("<Q", len(name_b)) + name_b
    out += struct.pack("<I", len(dims))
    out += b"".join(struct.pack("<Q", d) for d in dims)
    out += struct.pack("<I", ggml_type)
    out += struct.pack("<Q", offset)
    return out


def main():
    case, out_path = sys.argv[1], sys.argv[2]
    if case not in CASES:
        sys.exit(f"unknown case {case!r}; known: {', '.join(CASES)}")
    n_blocks = LAYOUT_TENSORS.get(case, 0)
    tensors = []
    for n in range(n_blocks):
        tensors.append((f"blk.{n}.attn_q.weight", (16, 16), GGML_F16, n * 512))
    # A file that carries blocks always carries unblocked tensors too, so the census
    # walk meets names it must not mistake for blocks.
    if n_blocks:
        tensors.append(("token_embd.weight", (16, 16), GGML_F16, n_blocks * 512))
    body = b"".join(encode(k, t, v) for k, t, v in CASES[case])
    header = b"GGUF" + struct.pack("<I", 3) + struct.pack("<Q", len(tensors)) + struct.pack("<Q", len(CASES[case]))
    table = b"".join(encode_tensor(n, d, t, o) for n, d, t, o in tensors)
    with open(out_path, "wb") as fh:
        fh.write(header + body + table)
    print(out_path)


if __name__ == "__main__":
    main()
