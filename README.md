# local-llm-playground

Minimal command-line playground for running small Hugging Face language models
locally via [llama.cpp](https://github.com/ggml-org/llama.cpp), tuned for
machines with limited CPU/RAM/GPU.

No Python, no big frameworks — just a PowerShell CLI, a downloaded llama.cpp
binary, and quantized `.gguf` model files.

## Quick start

```
.\llm.bat setup                  # one-time: downloads the llama.cpp CPU runtime
.\llm.bat list                   # see available models
.\llm.bat pull qwen2.5-0.5b      # download the lightest model (~380MB)
.\llm.bat run qwen2.5-0.5b       # start interactive chat
```

(`llm.bat` just forwards to `llm.ps1`; you can call `llm.ps1` directly from
PowerShell too.)

## Commands

| Command                        | Description                                      |
|---------------------------------|---------------------------------------------------|
| `list`                          | Show curated models and download status           |
| `setup`                         | Download the llama.cpp CPU runtime into `tools\`   |
| `pull <name>`                   | Download a model into `models\<name>\`             |
| `remove <name>`                 | Delete a model's folder to reclaim disk space      |
| `run <name> [options]`          | Start interactive chat with a downloaded model     |

Run options (all optional, defaults already picked for limited hardware):

- `-Threads <n>` — CPU threads (default: logical cores - 1)
- `-Ctx <n>` — context window in tokens (default: 2048; lower uses less RAM)
- `-GpuLayers <n>` — layers offloaded to GPU (default: 0 = CPU only)

Example on a very constrained machine:

```
.\llm.bat run qwen2.5-0.5b -Ctx 1024 -Threads 2
```

## Models

Models are picked for small size and low RAM use. Run `.\llm.bat list` for
the live table (sizes, RAM estimates, description). Roughly, from lightest
to heaviest: `smollm2-360m`, `qwen2.5-0.5b`, `tinyllama-1.1b`,
`llama-3.2-1b`, `qwen2.5-1.5b`.

The manifest lives in `models.json` — add an entry there (name, Hugging Face
repo, exact `.gguf` filename) to make more models available to `pull`/`run`.

## Disk layout

```
local-llm-playground\
  llm.ps1, llm.bat      the CLI
  models.json           manifest of available models
  models\<name>\        one folder per downloaded model — safe to delete anytime
  tools\llama.cpp\      the downloaded inference runtime
```

Deleting a `models\<name>` folder (or using `.\llm.bat remove <name>`) fully
removes that model; nothing else depends on it.

## Notes

- First run of `run`/`pull` downloads real files from the internet
  (Hugging Face and, for `setup`, GitHub) — sizes are shown before download.
- Everything runs on CPU by default. If you have an NVIDIA GPU and a CUDA
  build of llama.cpp, you can pass `-GpuLayers` to offload some layers.
- Type `/bye` or press Ctrl+C to exit a chat session.

## Embeddings

```
.\llm.bat embed qwen2.5-1.5b "The quick brown fox jumps" -Slice 1:4
```

Prints a float vector (JSON) for the text to stdout; status goes to stderr.
It starts `llama-server --embeddings` on a free local port, queries it once, and stops it.

- `-Slice start:end` — embed only that slice of the sentence (word indices, 0-based, end exclusive; either side optional)
- `-Pooling mean|last|cls|none` — default `mean` (`cls` for bge-base, set via `pooling` in `models.json`); `none` returns one vector per token (a matrix)
- `-NoNormalize` — skip L2 normalisation (default is normalised)
- `-Format json|csv`, `-Out <file>` — output format / write to a file

Note: these are the model's final hidden states, pooled — a contextual phrase embedding,
not the raw token-embedding-table lookup. Qwen is a chat model, not a trained sentence-embedding
model, so similarity quality is mediocre versus a dedicated embedding GGUF (which you can add to `models.json`).
