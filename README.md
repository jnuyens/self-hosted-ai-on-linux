# Self-Hosted AI on Linux

Exercise materials for the Linux Belgium course **Self-Hosted AI on Linux**, and the
companion book *Self-Hosted AI on Linux: Running, Adapting and Evaluating Open Models*
by Jasper Nuyens.

Course details and dates: <https://www.linuxbe.com/opensource-ai.html>

## Quick start

```bash
git clone https://github.com/jnuyens/self-hosted-ai-on-linux.git
cd self-hosted-ai-on-linux
./scripts/check-environment.sh
```

Chapter 1 walks through this. Later chapters assume the repository is already cloned.

## Structure

- `chapter1/` - Open models and the case for self-hosting
- `chapter2/` - Running open models on your own hardware
- `chapter3/` - Serving and operating models on Linux
- `chapter4/` - Your own documents: retrieval and structured output
- `chapter5/` - Tools, agents and MCP, contained
- `chapter6/` - Chat, speech, vision and documents on your own hardware
- `chapter7/` - Agentic coding on your own models
- `chapter8/` - Image, video and music generation
- `chapter9/` - Evaluating and adapting models
- `chapter10/` - Security, limits and regulation

Each chapter directory holds the template files, scripts and configuration examples
referenced from that chapter's exercises.

## Hardware tracks

The course runs on two hardware tracks, and participants choose one:

| Track | Hardware | Notes |
|-------|----------|-------|
| **A** (`cuda`) | NVIDIA GPU, 24GB class | Fast, but 24GB caps what fits. The mainstream tooling path. |
| **B** (`strix`) | AMD Strix Halo, 128GB unified memory | Fits models Track A cannot, but memory bandwidth limits speed and some tools do not run. |

Neither track is a subset of the other. Exercises cover both: where a step differs,
it says so under the same step number; where a step runs on one track only, it says
why and gives the other track an equivalent.

Set your track before you start:

```bash
export TRACK_ID=cuda     # or: strix
```

## Models

Every model used in the course is pinned by revision and checksum in
[`models.yaml`](models.yaml). Nothing in the exercises downloads a model implicitly.

[`MODELS.md`](MODELS.md) lists the pins per track, and `models.env` defines the model
paths for your shell once `TRACK_ID` is set to `cuda` or `strix`.

```bash
./scripts/prefetch.sh --chapter 2
```

On a Linux Belgium lab machine the cache is pre-seeded and the exercises run with no
network access at all. On your own machine, run the prefetch for a chapter before you
start it: some models are large.

## Requirements

- Ubuntu 26.04 LTS (what the lab machines run; other distributions will mostly work
  but are not what the exercises were verified against)
- A GPU matching one of the two tracks above
- Podman or Docker with GPU access
- Python 3.12 or later
- Roughly 400GB of free disk for the full model set

## Errata and corrections

Found something that does not work? Open an issue. Say which chapter, which step
number, and which track you are on.

## Licence

Dual-licensed by artifact type:

- **Code** (scripts, configuration, Containerfiles): GNU General Public License v3.0,
  see [`LICENSE`](LICENSE)
- **Prose and figures** (exercise text, diagrams, documentation): Creative Commons
  Attribution-ShareAlike 4.0 International, see [`LICENSE-CONTENT`](LICENSE-CONTENT)

Copyright 2026-2027 Jasper Nuyens and Linux Belgium.
