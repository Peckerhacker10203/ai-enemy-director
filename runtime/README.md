# The local model runtime

**Version 0.30 does not use this build.** Its one model, Liquid d1-2B, runs on the official release of llama.cpp, and setup downloads that. This folder keeps the recipe for tests with NVIDIA's Nemotron-Labs Dory. No release file comes from here.

AI Enemy Director runs its local model with `llama-server` of [llama.cpp](https://github.com/ggml-org/llama.cpp). The official builds cannot load NVIDIA's Nemotron-Labs Dory yet. This folder builds the official source with support for it. Other models run on the same code as in the official build.

The build has only what the Windows host needs: `llama-server` without the web interface, without HTTPS and without the functions that start other programs.

There is no copy of llama.cpp here.

| File | What it is |
|---|---|
| `source.env` | The official commit, the Git tree it becomes with the patches, and the name of our runtime |
| `patches/` | The patches in the order in which they apply, made with `git format-patch` |
| `source.sh` | Fetches the commit, applies the patches and compares the tree |
| `download.sh`, `downloads/` | The compiler and the official ZIPs with their SHA-256, and the script that fetches and checks them |
| `package.py` | Makes one ZIP for each backend from our server and the official graphics libraries |
| `NOTICE.txt`, `licenses/` | Go into the ZIPs: what this build is, who wrote the patches, and licences that llama.cpp has only as comments in its source or that belong to CUDA code |

## What we build and what is official

| Files | Origin |
|---|---|
| `llama-server.exe`, `llama*.dll`, `mtmd.dll`, `ggml.dll`, `ggml-base.dll`, `ggml-cpu-*.dll` | Built by us from the patched source |
| `ggml-vulkan.dll`, `ggml-cuda.dll` for CUDA 12.4 and 13.5 | Taken unchanged from the official release of the same tag |
| `libomp.dll` | LLVM's, unchanged |

The official libraries fit because the patches do not touch `ggml/`: our `ggml-base.dll` comes from the same source as theirs, and no option of our build changes a structure that they share. When ggml loads a backend, it compares `GGML_BACKEND_API_VERSION` and nothing else. llama.cpp makes its own release in the same way: one job builds the server with Clang, others build the graphics libraries with the Microsoft and NVIDIA compilers, and the release puts them together.

## The patches

| Patch | Origin |
|---|---|
| `0001` | [ggml-org/llama.cpp#30306](https://github.com/ggml-org/llama.cpp/pull/30306) by Brian Chmiel, head `ea9494b` of 2026-12-02. Only the files that load and run a model: the conversion scripts, the quantizer and their tests are left out. |
| `0002` | Ours. Refuses model files that patch 0001 would run wrongly. |
| `0003` | Ours. Adds Dory to `test-llama-archs`, with files that must be refused. |

Both llama.cpp and the patches are under the MIT licence. The pull request is open and had no complete review by the maintainers when we took it.

Dory repeats its middle layers: `dory.num_loops` in the model file says how often, 1 to 4. `llama-server --override-kv dory.num_loops=int:3` changes it. llama.cpp only warns about an override with another type than `int` and then uses the value of the file, so check the log for `Using metadata override`.

The pull request also has a cache mode `last_loop`, which needs less memory. We refuse it: all loops then share one cache, and the answer depends on how the prompt was split into batches. A model file says `dory.recurrent_kv_cache_mode = per_loop` or nothing.

## Build

Start the workflow `Runtime` by hand: Actions, Runtime, Run workflow, or `gh workflow run runtime.yml`. It needs no secret. GitHub offers the button only when the file is on the default branch.

The commit of the source, the actions, the compiler and the official ZIPs are pinned. The Microsoft libraries, the Windows SDK, CMake, Ninja, 7-Zip and Git are not: they come with GitHub's runner image, which changes about every week. Two builds of one commit can therefore differ. The log of the job names the version of the image.

The result is the artifact `runtime`, kept for 14 days: a ZIP for CPU, Vulkan, CUDA 12.4 and CUDA 13.5, and `SHA256SUMS.txt`. GitHub signs where the ZIPs come from. To check one:

```
gh attestation verify llama-b12973-dory.1-bin-win-cpu-x64.zip --repo Peckerhacker10203/ai-enemy-director-WIP-
```

The workflow publishes nothing. The ZIPs go to a release by hand, after they ran on Windows with both models.

NVIDIA's CUDA libraries are not in the ZIPs. They come from the official release unchanged, as `cudart-llama-bin-win-cuda-12.4-x64.zip` and `cudart-llama-bin-win-cuda-13.5-x64.zip` of the tag in `source.env`.

## Update

1. Take the new commit of the tag: `git ls-remote https://github.com/ggml-org/llama.cpp.git refs/tags/bNNNNN`.
2. In a clone of llama.cpp, check out that commit and apply `patches/*.patch` with `git am -3`. Read what changed in the files the patches touch, also where they apply without a conflict. Compare the pull request with patch 0001: `git diff` between the old and the new head shows what its authors fixed since. The patches must still not touch `ggml/`. Otherwise the official graphics libraries do not fit, and we have to build them too.
3. Run `test-llama-archs` of the patched source, on the CPU and on a GPU. It must pass for every architecture.
4. Write the patches again with `git format-patch --zero-commit --no-signature --full-index -o patches COMMIT`, and put the commit, the new tree (`git rev-parse HEAD^{tree}` of the clone) and a new name into `source.env`. Run `source.sh` into an empty place: it must agree. `git format-patch` writes the address of the original author into patch 0001. Put `brianchmielNV@users.noreply.github.com` in its place: this repository has no e-mail addresses of people.
5. Put the official ZIPs of the new tag into `downloads/official.txt`. GitHub gives their SHA-256: `gh api repos/ggml-org/llama.cpp/releases/tags/bNNNNN --jq '.assets[] | .digest + " " + .name'`. Compare the `ggml-cpu-*.dll` in them with `PROCESSORS` in `package.py`. Compare the server job and `downloads/llvm.txt` with `windows-cpu` in `.github/workflows/release.yml` of the new commit.
6. Compare the answers with the runtime in use, on the same model files and with temperature 0. For Dory: `/completion` with `n_probs` of the whole vocabulary for the first token and the text after it, for prompts of 50 to 4,000 tokens and each loop count. For the decision model: the recorded questions, through `/v1/systemone`. Two builds with other GPU kernels differ in the last digits, so compare the difference with that between two settings of one build, such as `--ubatch-size 256` and `512`.
7. Change the tag and the commit in `NOTICE.txt` and the table of the patches.

## Drop it

When llama.cpp has taken the support for Dory, use its official builds again and delete this folder and the workflow. Before that, check as in step 6 that the official build answers as ours does, that it reads the same GGUF file (the names of the metadata and tensors may change in the review), and that it counts the layers in a way that `--gpu-layers` of the host still puts all of them on the GPU.
