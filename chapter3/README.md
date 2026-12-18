# Chapter 3: Serving and Operating Models on Linux

**Day 1** of the Self-Hosted AI on Linux course.

## What this chapter covers

- Continuous batching, paged attention and prefix caching
- OpenAI-compatible APIs and gateways
- Hosting several models on shared GPUs
- Deployment with systemd, containers or Kubernetes
- Monitoring, updates and capacity planning
- Token accounting: cost per request compared to a cloud API

## Files in this directory

Template files, scripts and configuration examples referenced from the Chapter 3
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
with `../scripts/prefetch.sh --chapter 3` before you start. On a Linux Belgium
lab machine they are already cached, and the exercises run offline.
