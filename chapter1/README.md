# Chapter 1: Open Models and the Case for Self-Hosting

**Day 1** of the Self-Hosted AI on Linux course.

## What this chapter covers

- Why self-host: data locality, cost, control and independence
- Open weights versus open source
- Licence families and what each permits for commercial use
- Dense models and Mixture of Experts
- Reasoning models and test-time compute
- Setting up a Linux AI workstation: drivers, CUDA and ROCm, containers with GPU access

## Files in this directory

Template files, scripts and configuration examples referenced from the Chapter 1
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
with `../scripts/prefetch.sh --chapter 1` before you start. On a Linux Belgium
lab machine they are already cached, and the exercises run offline.
