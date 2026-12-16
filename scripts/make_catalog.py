#!/usr/bin/env python3
"""Builds Sources/ZFight/Resources/models.json from Hugging Face.

Each entry lists every file of a Core ML package with its size and SHA-256,
so the app can verify downloads. LFS files carry their SHA-256 in the tree
API; small files are downloaded and hashed here.
"""
import hashlib, json, sys, urllib.request

MODELS = [
    # id, tool, quality, name, repo, package, licence, nonCommercial, notes
    dict(id="birefnet-lite", tool="cutout", quality="fast", name="BiRefNet Lite",
         repo="getcay/birefnet-lite-coreml", package="BiRefNetLite-1024-FP16Compute-FP32IO.mlpackage",
         licence="MIT", nonCommercial=False, inputSize=1024, inputName="image", outputName="mask_logits",
         inputKind="nchwFloat", normalization="imagenet", computeUnits="all", runSeconds=2),
    dict(id="birefnet", tool="cutout", quality="balanced", name="BiRefNet",
         repo="avencera/birefnet-coreml-gpu", package="BiRefNet_1024_fp16.mlpackage",
         licence="MIT", nonCommercial=False, inputSize=1024, inputName="image", outputName="mask",
         inputKind="nchwFloat", normalization="imagenet", computeUnits="cpuAndGPU", runSeconds=6),
    dict(id="rmbg-2", tool="cutout", quality="best", name="RMBG 2.0",
         repo="VincentGOURBIN/RMBG-2-CoreML", package="RMBG-2-native-int8.mlpackage",
         licence="CC BY-NC 4.0", nonCommercial=True, inputSize=1024, inputName="input", outputName="output_3",
         inputKind="nchwFloat", normalization="imagenet", computeUnits="cpuAndGPU", runSeconds=8),
    dict(id="depth-anything-v2-small", tool="depth", quality="fast", name="Depth Anything V2 Small",
         repo="apple/coreml-depth-anything-v2-small", package="DepthAnythingV2SmallF16.mlpackage",
         licence="Apache 2.0", nonCommercial=False, inputSize=518, inputName="image", outputName="depth",
         inputKind="image", normalization="none", output="inverseDepth", computeUnits="all", runSeconds=1),
    dict(id="depth-anything-3-base", tool="depth", quality="balanced", name="Depth Anything 3 Base",
         repo="mlboydaisuke/Depth-Anything-3-Base-CoreML", package="DepthAnythingV3_base_504.mlpackage",
         licence="Apache 2.0", nonCommercial=False, inputSize=504, inputName="image", outputName="depth",
         inputKind="image", normalization="none", output="depth", computeUnits="all", runSeconds=4),
    dict(id="depth-pro", tool="depth", quality="best", name="Depth Pro",
         repo="coreml-projects/DepthPro-coreml-normalized-inverse-depth", package="DepthProNormalizedInverseDepth.mlpackage",
         licence="Apple Sample Code Licence", nonCommercial=False, inputSize=1536, inputName="image",
         outputName="normalizedInverseDepth", inputKind="image", normalization="none", output="inverseDepth",
         computeUnits="cpuAndGPU", runSeconds=60),
]

def get(url):
    with urllib.request.urlopen(url) as r:
        return r.read()

out = []
for m in MODELS:
    tree = json.loads(get(f"https://huggingface.co/api/models/{m['repo']}/tree/main?recursive=true"))
    files = []
    for f in tree:
        if f["type"] != "file" or not f["path"].startswith(m["package"] + "/"):
            continue
        url = f"https://huggingface.co/{m['repo']}/resolve/main/{f['path']}"
        lfs = f.get("lfs")
        sha = lfs["oid"] if lfs else hashlib.sha256(get(url)).hexdigest()
        files.append(dict(path=f["path"], url=url, size=f["size"], sha256=sha))
    assert files, m["id"]
    m = dict(m); m["files"] = files; m["bytes"] = sum(f["size"] for f in files)
    out.append(m)
    print(m["id"], m["bytes"], len(files), file=sys.stderr)

json.dump({"version": 1, "models": out}, open(sys.argv[1], "w"), indent=2)
