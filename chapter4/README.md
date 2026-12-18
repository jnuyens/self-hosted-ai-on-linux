# Chapter 4: Your Own Documents: Retrieval and Structured Output

**Day 2** of the Self-Hosted AI on Linux course.

## What this chapter covers

- Self-hosted embedding models and vector search on Linux
- Chunking strategies, hybrid search and reranking
- Access control enforced in retrieval, not in the prompt
- Structured output with constrained decoding
- Context windows and their practical limits

## Files in this directory

Template files, scripts and configuration examples referenced from the Chapter 4
exercises. Nothing here is meant to be read on its own: each file is used at a
numbered step in the exercise document.

## Hardware tracks

Exercises in this chapter are written for both lab tracks:

- **Track A (`cuda`)**: NVIDIA GPU, 24GB class, CUDA
- **Track B (`strix`)**: AMD Strix Halo, 128GB unified memory, ROCm or Vulkan

Where a step differs between tracks, the exercise says so under the same step
number. Where a step can only run on one track, the exercise says why and gives
the other track a substitute that teaches the same thing.

## Models

This chapter's models are pinned in [`../models.yaml`](../models.yaml). Fetch them
with `../scripts/prefetch.sh --chapter 4` before you start. On a Linux Belgium
lab machine they are already cached, and the exercises run offline.
