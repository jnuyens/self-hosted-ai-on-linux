# Chapter 8: Image, Video and Music Generation

**Day 3** of the Self-Hosted AI on Linux course.

## What this chapter covers

- Diffusion models: how image generation works
- Generating and editing images with open models and ComfyUI workflows
- Video generation: what runs on a workstation, and what it costs in GPU time
- Music and audio generation with open models
- Training a LoRA for your own style or product
- Model licences, copyright and labelling generated content

## Files in this directory

Template files, scripts and configuration examples referenced from the Chapter 8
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
with `../scripts/prefetch.sh --chapter 8` before you start. On a Linux Belgium
lab machine they are already cached, and the exercises run offline.
