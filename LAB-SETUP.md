# Lab setup

How to take a clean Ubuntu 26.04 machine to the point where
[`scripts/check-environment.sh`](scripts/check-environment.sh) says it is ready, on either
hardware track. `scripts/setup-lab.sh` performs the steps that can be scripted and numbers them
the same way this document does, so you can read a step here and watch the same number go past
there. On a Linux Belgium lab machine this is already done for you: read it anyway, because
Module 1 asks you to run the check and Module 2 asks you about the memory ceiling in step 4.

There is no disk image to download. The lab image is this procedure plus the script beside it.

## What has been run, and what has not

**Track B (`strix`, AMD Strix Halo, 128GB unified memory) was followed end to end on real
hardware on 2026-12-28**, and every measured number below comes from that machine on that day.

**Track A (`cuda`, NVIDIA 24GB class) has never been run.** It is written and reviewed against
vendor documentation, and no NVIDIA machine was available to run it on. Reviewed 2026-12-28
against AMD's RDNA3.5 system optimization page and ROCm install quick start (documentation
version 10.2.0, read 2026-12-27 and recorded in the project research) for the shared parts, and
against the NVIDIA Container Toolkit installation and Container Device Interface documentation,
which the project holds at second hand rather than having read again on the day. Treat no
command in a Track A step as having been run until you have run it yourself. Step 6 is worse
than unrun on Track A: there is nothing for it to do yet, and it says so.

**"Reviewed" is doing less work in that paragraph than it looks, and here is the exact
provenance.** The Track A paths of `scripts/reset-lab.sh`, `scripts/setup-lab.sh` and
`scripts/check-environment.sh` were written from vendor documentation **as summarised in the
project's own research notes**, not from vendor pages opened on the day, and the device node
names they match on came from that summary. A fresh vendor review is owed before the Track A
hardware window and has not happened. So a Track A command here carries two gaps, not one: it
has never been run, and the documentation behind it was read at one remove.

## What the rebuild proof covers, and what it does not

The Track B run was performed from a clean container and a fresh copy of this tree under a new
prefix on the one machine the project has. It was **not** performed from a bare metal reinstall,
because that machine is the only verification hardware there is and reinstalling it would have
cost the project its ability to verify anything at all.

So the run proves: the step order works, each command does what this document says it does, the
script is idempotent on a real machine, and the end state passes the check. It does **not**
prove: that a freshly installed Ubuntu 26.04 host reaches the same state, because every
measurement so far shares a hypervisor kernel (step 1), or that the rootless container path
works, because every container in the campaigns ran as root inside the lab container.

## Before you start

| | Track A (`cuda`) | Track B (`strix`) |
|---|---|---|
| Hardware | NVIDIA GPU, 24GB class | AMD Strix Halo, 128GB unified memory |
| Distribution | Ubuntu 26.04 LTS | Ubuntu 26.04 LTS |
| Disk for the baseline models | at least 80 GiB free, see step 5 | at least 80 GiB free, see step 5 |
| Privileges | sudo on the machine | sudo on the machine |

Set your track first. Every step below reads it, and so do both scripts:

```bash
export TRACK_ID=cuda     # or: strix
```

Then clone this repository and look at what the script would do before it does it:

```bash
git clone https://github.com/jnuyens/self-hosted-ai-on-linux.git
cd self-hosted-ai-on-linux
./scripts/setup-lab.sh --dry-run
```

The dry run changes nothing and names every step it would perform, including the ones that need
root. Read it once. Then run it without `--dry-run`, or follow the steps by hand below.

## 1. Distribution and kernel

```bash
. /etc/os-release && echo "$PRETTY_NAME"
uname -r
```

Ubuntu 26.04 LTS is the distribution both tracks were worked on. The script refuses to run on
anything else unless you pass `--allow-other-distro`, because the package names, the device
access rule in step 3 and the memory mechanism in step 4 are all distribution specific and none
of them has been tried anywhere else.

**The kernel needs no work on Ubuntu 26.04, and here are both numbers so you can see why.**

| | Value | Where it comes from |
|---|---|---|
| Documented minimum, Ubuntu 24.04 HWE | 6.17.0-19.19~24.04.2 | AMD's RDNA3.5 page, read 2026-12-27 |
| Documented minimum, Ubuntu 24.04 OEM | 6.14.0-1018 | the same page |
| Documented minimum, every other distribution | Linux 6.18.4 | the same page |
| What Ubuntu 26.04 ships | `linux-image-generic` 7.0.0-42.42, upstream 7.0.0 | the distribution's own package index, read 2026-12-27, **not measured by this project** |
| Measured on the project's Track B machine | 7.3.7-1-pve | `uname -r` on 2026-12-28 |

The measured release is the honest one and it is also the awkward one: that machine runs the lab
in a container, a container shares its host's kernel, and 7.3.7-1-pve is the hypervisor's kernel.
It is far above the documented floor, so nothing in the campaigns was blocked by a kernel, but it
describes the hypervisor and not Ubuntu 26.04. **The question of whether the kernel Ubuntu 26.04
actually ships initialises compute on this chip is therefore still open in this project, and
settling it needs a bare metal install or a virtual machine with the GPU passed through.** On a
single GPU machine, passing the GPU through takes the display with it, which is why it was not
attempted.

On Track A the same table does not apply: the two kernel commits it is about are in the AMD
compute driver. Use the driver release the vendor pairs with your CUDA version instead, which is
step 3.

## 2. Packages

```bash
sudo apt update
sudo apt install -y podman crun curl ca-certificates git python3-yaml
```

Track B adds the Vulkan user space, which is all the Vulkan path needed on the real machine. No
ROCm on the host, no compilation, no `HSA_OVERRIDE_GFX_VERSION`:

```bash
sudo apt install -y vulkan-tools mesa-vulkan-drivers
vulkaninfo --summary | head -20
```

`vulkaninfo --summary` is the host side device query on this track, and it is the only one the
lab has: there is no host ROCm here, so there is no `rocminfo` either, and that is deliberate.
The GPU architecture string is read inside the container image instead, which step 8 covers. A
second device named `llvmpipe` in that summary is the software fallback and is expected.

Track A installs no GPU packages from the distribution here. Its driver and container toolkit
come from the vendor repository in step 3 instead.

Three of those names look like they should already be there and are not.

- **`curl`** and **`ca-certificates`** are absent from a bare Ubuntu 26.04 image.
  `scripts/prefetch.sh` stopped with `curl is required to fetch models and was not found on PATH`
  before anything downloaded.
- **`git`** is absent too, and its absence is worse because it fails somewhere else: the check in
  step 8 reported `fail git not found` and exited 1 for a reason that had nothing to do with the
  lab, which looks exactly like a broken setup.

**`python3-yaml` has to come from the distribution, not from `pip install --user`.**
`scripts/prefetch.sh` runs its embedded Python with the isolated flag, which ignores user site
packages on purpose so that nobody's environment can inject a module into a script that parses a
manifest and builds URLs. A module installed with `pip --user` is therefore reported as missing
even though `python3 -c "import yaml"` finds it. If you see that error, this is why.

`pipx` is deliberately not in the list. See step 4.

## 3. GPU access

### Track B

The lab grants access with the vendor documented device rule, not with group membership:

```bash
sudo tee /etc/udev/rules.d/70-amdgpu.rules > /dev/null <<'EOF'
KERNEL=="kfd", GROUP="render", MODE="0666"
SUBSYSTEM=="drm", KERNEL=="renderD*", GROUP="render", MODE="0666"
EOF
sudo udevadm control --reload-rules
sudo udevadm trigger
```

**The choice, and what it costs.** The alternative is `sudo usermod -a -G render,video $LOGNAME`,
which is the tighter permission but only takes effect after you log out and back in. In a four
day course that re-login is a real cost, paid by everyone, on the first morning. The rule costs
something too, and it is this: every local user on the machine can then open the GPU. That is
accepted on a single seat lab machine and it would not be accepted on a shared one. If your
machine has other users, use the group instead and plan for the re-login.

### Track A

The vendor driver and `nvidia-container-toolkit` come from the vendor repository, and container
access goes through a generated Container Device Interface specification rather than through a
runtime hook, which is the route the vendor supports for rootless containers:

```bash
sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml
nvidia-ctk cdi list
```

Regenerate that file after any driver change: a stale specification is the usual reason a
container that worked yesterday reports no GPU today. Containers then take `--device
nvidia.com/gpu=all` rather than a device path.

## 4. Memory for the GPU

### Track B: the shared memory ceiling

On this part the GPU memory is taken from host RAM as a shared pool, so there is a ceiling and
the ceiling matters. Keep the firmware reservation of dedicated video memory small, around half
a gigabyte, and raise the shared ceiling instead. The control is a kernel module parameter
counted **in pages of 4096 bytes, not in bytes and not in gigabytes**.

```bash
# 112 GiB, as pages: 112 * 1024 * 1024 * 1024 / 4096
echo 'options ttm pages_limit=29360128' | sudo tee /etc/modprobe.d/ttm.conf
sudo update-initramfs -u    # only if the ttm module is inside your initramfs, see below
sudo reboot
```

**Size it by arithmetic before you set it.** `scripts/setup-lab.sh` computes two figures and
prints both: a floor, which is what a baseline exercise was measured to need, and the figure it
is about to set. It refuses a value under the floor unless you pass `--force-ceiling`, and it
refuses a value over the machine's own memory with or without that flag. The floor is 13 GiB,
which is the largest device footprint measured in the project's Track B campaign, 13107011584
bytes for the 20B MXFP4 model at a 32768 token context across both GPU memory pools, grown to the
largest context the exercises use and rounded up. The default it sets is 90 percent of system
memory. On the project's own machine that arithmetic lands on 112 GiB, which is exactly the
ceiling that machine was already running, which is the best check on the arithmetic available.

A ceiling set too low is worse on this hardware than one set too high, because the shortfall
becomes spill rather than a clean refusal. Compute the figure from the memory budget table in the
course materials, set it once, and move on.

**The chosen mechanism, and why it is a file and not the vendor tool.** AMD documents `amd-ttm`
from `amd-debug-tools` for this. It was installed on the project's Track B machine on 2026-12-28
and measured rather than taken on trust, and the measurement is why this document writes the file
by hand instead:

- `amd-ttm --set 24` wrote the file correctly, then asked `Would you like to reboot the system
  now? (y/n):` on standard input. With standard input not a terminal it raised `EOFError`,
  printed a Python traceback and exited 1, **after** the write had already succeeded. A script
  that checks the exit status therefore reads a success as a failure, and there is no
  non-interactive flag.
- It carries 371 MB of dependencies, matplotlib, pandas, seaborn, plotly, numpy and Pillow among
  them, for one line of configuration.
- It also validates the value against total system memory, which a hand written file does not. Do
  that part yourself, with the arithmetic above.

The one line above is exactly what the tool writes, read back off the machine byte for byte with
`od -c`. The only other thing the tool does that matters is the initramfs: it regenerates it, but
only when the `ttm` module is genuinely inside the image, because otherwise the module loads from
the root filesystem and reads your file directly. Check before you spend the minutes:

```bash
lsinitramfs /boot/initrd.img-"$(uname -r)" | grep -c 'gpu/drm/ttm/ttm.ko'
```

If that prints 0, skip `update-initramfs`. `ttm` was a loadable module on the kernel this was
measured on, so a file under `/etc/modprobe.d` reaches it at all; on a kernel that builds `ttm`
in, it would not, and the ceiling would have to come from the kernel command line instead.

Read the value back after the reboot:

```bash
cat /sys/module/ttm/parameters/pages_limit
```

### Track A: there is no ceiling to set

The card's memory is dedicated. It is not taken from host RAM, there is no shared pool, and it is
released when the process exits, so there is no persistent ceiling and this step writes nothing.
**The equivalent is the same arithmetic against a different number:** size every context against
the card's own memory figure, which `nvidia-smi --query-gpu=memory.total --format=csv` reports,
instead of against a ceiling you set. On a 24GB card that arithmetic bites much sooner than it
does on 128GB of unified memory, which is the whole reason the exercises state a budget per
track.

## 5. Model cache

```bash
sudo mkdir -p /srv/course-models
sudo chown "$(id -un):$(id -gn)" /srv/course-models
./scripts/prefetch.sh --all
./scripts/prefetch.sh --all --verify-only
```

`prefetch.sh` is the only thing in the course that downloads a model. `setup-lab.sh` calls it
rather than fetching anything itself, so there is one download path to trust and not two. A
transfer that stops part way continues from the byte it stopped at, and every file is checked
against the sha256 in [`models.yaml`](models.yaml) on every run, including files it found already
present.

**Size the disk for the models plus the images plus working space, not for the models.** This is
the trap, with the figures that sprang it:

| | Bytes | GiB |
|---|---:|---:|
| The six pinned baseline model files | 39,132,112,320 | 36.45 |
| Free disk before the fetch, on a 48 GiB root filesystem | 46,153,244,672 | 42.99 |
| Margin after the models alone | 7,021,132,352 | 6.54 |
| The three pinned Track B container images, in container storage | about 9,320,000,000 | about 8.68 |
| Margin after the models **and** the images | about -2,300,000,000 | about -2.1 |

The margin after the models is the figure that looks safe, and it is the wrong figure: the images
land on the same filesystem and take it negative. That root filesystem was grown by 30 GiB to
78 GiB to carry on, after which the whole set fitted with 26.1 GiB free. **Plan at least 80 GiB,
and more if you want a second copy:** copying the cache somewhere else needs another 36.45 GiB,
which is why only a two model subset was copied during verification.

The fetch itself took about 12 minutes for 36.45 GiB over one stream on the machine it was
measured on, which says more about that uplink than about the files.

The cache holds a flat file per model directory, with no shared blobs and no symbolic links into
snapshot directories. That is a property of fetching with `curl` against a revision pinned URL,
not luck, and it is why the cache copies with ordinary tools. If you do copy it, use `cp -a` and
then check for links that point at nothing, because a listing shows such a file with a size and a
date and opening it fails:

```bash
find /path/to/copy -xtype l
./scripts/prefetch.sh --all --verify-only    # with COURSE_MODEL_CACHE pointing at the copy
```

Both tracks fetch the same baseline models. The manifest says which chapters each one serves.

## 6. Pinned container images

```bash
. ./models.env                      # needs TRACK_ID set
podman pull "$IMAGE_KYUZ0_VULKAN_RADV"
```

Images are pulled **by digest, never by tag**, so the bytes cannot change between the day the
course pinned them and the day a room of people pulls them. `setup-lab.sh` reads the digests out
of `models.env`, refuses any reference that names no digest, and skips any image already on the
machine.

**That one image is the default on purpose: Track B runs the Vulkan RADV backend.** The reason,
in one sentence: across three interleaved passes of the same engine build on the same model
file, it led at the deepest context the exercises use, clearly over the ROCm arm and narrowly
over the other Vulkan image, and it needs no compute node passed into the container. The
figures, the arms it was compared against and the questions the choice leaves open are in the
course's own decision record, `decisions/0001-track-b-software-path.md`, which lives in the
authoring tree and is not part of this repository.

**The ROCm arm is pinned beside it, as `IMAGE_KYUZ0_ROCM`, and it is the alternative rather
than a leftover.** Prefer it when a step has to show the vendor runtime itself, when something
needs a HIP library path, or when you want to compare the two backends on your own machine
rather than take the default on trust. It starts faster and holds slightly less memory at depth,
and it gives up the deep prefill margin to do so. It also needs `/dev/kfd`, which the table
below is about. Neither arm needed an isolation relaxation.

If a pull stops with this, you are not on a machine, you are inside one:

```
newuidmap: write to uid_map failed: Operation not permitted
Error: cannot set up namespace using "/usr/bin/newuidmap": exit status 1
```

A rootless container needs a user namespace of its own, and a machine that is already inside an
unprivileged container cannot nest one. The lab machines are not like that, and this is in the
document because the project's own verification machine is: the Track B rebuild hit exactly this
line and finished its container steps as root instead. If you see it on your own machine, you are
in a container, a sandbox or a restricted namespace, and no amount of retrying will change it.

### Track A: there is nothing here to pull yet

**No Track A container image is pinned.** There is no NVIDIA machine to verify one against, and
the manifest does not pin a reference nobody has run; the comment above the `images:` block in
[`models.yaml`](models.yaml) records that gap with its date. The consequence for you is concrete:
on `cuda` the generated `models.env` carries model variables and no `IMAGE_` variable at all, so
there is no digest to pull and this step has nothing to do. `setup-lab.sh` reports that by name
instead of looping zero times and calling the step finished.

It closes when the Track A lab machine is built, and at the latest at the pin refresh before the
`refresh_due` date in [`models.yaml`](models.yaml), 2027-03-15. Until then, **this is what you do
by hand**: either run the engine on the host rather than in a container for the steps that need
one, or choose a CUDA image yourself, resolve it to a digest and record that digest, knowing that
the course has not run it and that nothing in these materials is evidence about it.

### Track B: the device arguments, settled by a run

Two sources disagreed about how to pass the GPU into the container, so neither is quoted here.
This is what happened on the real machine on 2026-12-28, on podman 5.7.0 with crun 1.21, across
all three pinned images:

| Device arguments | Result | Exit |
|---|---|---:|
| `--device /dev/dri` | `Error: no devices found in /dev/dri: invalid argument` | 125 |
| `--device /dev/dri/renderD128` | the engine listed the GPU | 0 |
| `--device /dev/dri/renderD128 --device /dev/kfd` | the engine listed the GPU, ROCm image | 0 |
| `--device /dev/dri/renderD128` only, ROCm image | `no ROCm-capable device is detected`, then `Available devices: (none)` | **0** |

**Use the render node form.** The directory form failed for every image, before any image code
ran, so that failure is in the container engine's handling of the path and not in the backend.
Whether it behaves the same on a bare metal install, where `/dev/dri` also holds a card node, was
not tested, so read this as "the render node form worked everywhere here" and not as "the
directory form is broken".

Two more things those runs settled. A Vulkan image needs no compute node. A ROCm image without
`/dev/kfd` **exits 0 and finds nothing**, which is the row in that table worth remembering,
because a step that reports success and did nothing is harder to notice than one that fails.

Nothing in any of the campaign's runs needed an isolation relaxation. `--security-opt
label=disable` and `--security-opt seccomp=unconfined` appear in community recipes for this chip
and were not required on this machine, so they are not in this procedure. Add one only if you
have a run that shows you need it.

## 7. Lab environment

```bash
sudo tee /etc/profile.d/course-shai-lab-env.sh > /dev/null <<EOF
if [ -r "$PWD/scripts/lab-env.sh" ]; then
  . "$PWD/scripts/lab-env.sh"
fi
EOF
```

[`scripts/lab-env.sh`](scripts/lab-env.sh) points the tools at the cache and turns off the
network paths and the telemetry. Installing it for login shells means an exercise behaves the
same whether you started from a fresh login or not.

**Be precise about what those variables prove, because it is less than it looks.** On a lab
machine as built, the Python Hugging Face client is not installed at all: it is absent from the
lab machine and from all three pinned images, checked on 2026-12-28. So `HF_HUB_OFFLINE` and
`HF_HUB_DISABLE_UPDATE_CHECK` currently guard a client that is not there, and `LLAMA_ARG_OFFLINE`
is the one doing the work. Every variable stays, because they cost nothing, a later module may
install that client and your own machine may already have it. What they do not do is demonstrate
that a machine is offline.

What demonstrates it is a route check run **inside** the same namespace the exercise runs in, and
Module 1 does exactly that. A check run outside the namespace reports a reachable hub while the
exercise beside it has no route at all, which was recorded as a matched pair during verification.
And an exercise that names a local model file proves nothing either way: it never touches the hub,
so it succeeds identically with the offline environment and without it, and with a network and
without one.

## 8. Check, then see a reset once

The setup is finished when the check says so, not when this document runs out:

```bash
./scripts/check-environment.sh
```

Problems block and the script exits 1; warnings inform and it still exits 0. Read the warnings
anyway. Two you may see, and what they mean:

- A free disk warning under 50 GB is correct and is step 5 talking to you.
- An architecture warning is a string search inside the image and it can miss. The architecture
  string lives in the backend library, `libggml-hip.so`, and **not** in `libllama.so.1`, which
  carries none: measured on 2026-12-28 at 235 matches against 0 in the same image. The
  passthrough line above it is the one that decides.

Then run the reset in dry run, once, now, while nothing depends on it:

```bash
./scripts/reset-lab.sh --dry-run
```

It lists exactly what the end of a module removes and what it reports and leaves alone. The model
cache survives, your home directory is never touched, and the pinned images are checked by digest
and never removed. Seeing that once here is cheaper than reading it for the first time at the end
of Module 2.

## The two choices this procedure made for you

| Choice | What the lab does | The alternative | What it costs |
|---|---|---|---|
| GPU access, Track B | the device rule in step 3 | `usermod -a -G render,video` | every local user on the machine can open the GPU, accepted on a single seat machine only |
| Shared memory ceiling, Track B | writes `/etc/modprobe.d/ttm.conf` by hand, step 4 | `amd-ttm --set N` from `amd-debug-tools` | you check the value against system memory yourself, which the tool would have done |

Both are recorded here rather than left in a script, because a reader who copies a command
without the reason is exactly the reader these two lines are for.

## Licence

Code in this repository is under the GNU General Public License v3.0 and prose under Creative
Commons Attribution-ShareAlike 4.0 International. See [`README.md`](README.md).
