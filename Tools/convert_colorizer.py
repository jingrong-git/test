#!/usr/bin/env python3
"""Convert the open-source "Colorful Image Colorization" model to Core ML.

Produces Colorizer.mlpackage for RenewMyOldPhoto's Colorize feature.

Model: Richard Zhang, Phillip Isola, Alexei A. Efros et al.
       https://github.com/richzhang/colorization (BSD 2-Clause licence)
  * siggraph17 (default) - "Real-Time User-Guided Image Colorization", better colours
  * eccv16               - "Colorful Image Colorization", the original model

Steps (on your Mac, in Terminal):
    git clone https://github.com/richzhang/colorization.git
    python3 -m venv venv && source venv/bin/activate
    pip install torch coremltools
    python3 Tools/convert_colorizer.py --repo colorization

Then drag Colorizer.mlpackage into the RenewMyOldPhoto folder in Xcode (it is
bundled and loaded at launch), or choose "Load Colorization Model..." in the app.

The converted model takes the L (lightness, 0...100) channel as a
1x1xSIZExSIZE array named "L" and returns the predicted a/b colour channels as a
1x2xSIZExSIZE array named "ab", which is exactly what PhotoColorizer.swift expects.
"""
import argparse
import importlib.util
import os
import sys
import types


def stub_unused_modules() -> None:
    """The colorizers package imports IPython, Pillow and scikit-image for its
    demo helpers, but the models themselves don't use them. Provide empty
    stand-ins for any that aren't installed so they don't have to be."""
    stubs = {
        "IPython": {"embed": lambda *a, **k: None},
        "PIL": {"Image": types.ModuleType("PIL.Image")},
        "skimage": {"color": types.ModuleType("skimage.color")},
    }
    for name, attributes in stubs.items():
        if importlib.util.find_spec(name) is not None:
            continue
        module = types.ModuleType(name)
        for attribute, value in attributes.items():
            setattr(module, attribute, value)
            if isinstance(value, types.ModuleType):
                sys.modules[f"{name}.{attribute}"] = value
        sys.modules[name] = module


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repo", default="colorization",
                        help="path to a clone of github.com/richzhang/colorization")
    parser.add_argument("--model", choices=["siggraph17", "eccv16"], default="siggraph17")
    parser.add_argument("--size", type=int, default=256,
                        help="model input size in pixels (default 256, what the models were trained at)")
    parser.add_argument("--output", default="Colorizer.mlpackage")
    args = parser.parse_args()

    # coremltools ships its native parts (needed to save .mlpackage files)
    # only for Python 3.10-3.13. On newer Python, pip builds it without them
    # and conversion fails at the end with "BlobWriter not loaded".
    if not ((3, 10) <= sys.version_info[:2] <= (3, 13)):
        sys.exit(
            f"This is Python {sys.version_info.major}.{sys.version_info.minor}, but coremltools "
            "needs Python 3.10-3.13 to save Core ML models.\n"
            "With conda:     conda create -n coreml python=3.12 -y && conda activate coreml\n"
            "With Homebrew:  brew install python@3.12 && python3.12 -m venv venv312 "
            "&& source venv312/bin/activate\n"
            "Then: pip install torch coremltools && python Tools/convert_colorizer.py --repo colorization")

    if not os.path.isdir(os.path.join(args.repo, "colorizers")):
        sys.exit(f"Can't find the colorizers package in '{args.repo}'. "
                 "Clone https://github.com/richzhang/colorization and pass --repo.")
    sys.path.insert(0, os.path.abspath(args.repo))
    stub_unused_modules()

    import coremltools as ct
    import torch
    from colorizers import eccv16, siggraph17

    print(f"Loading pretrained {args.model} weights...")
    net = (siggraph17 if args.model == "siggraph17" else eccv16)(pretrained=True).eval()

    class LabColorizer(torch.nn.Module):
        """L (0...100) in, a/b (about -110...110) out."""

        def __init__(self, inner: torch.nn.Module) -> None:
            super().__init__()
            self.inner = inner

        def forward(self, lightness: torch.Tensor) -> torch.Tensor:
            return self.inner(lightness)

    wrapper = LabColorizer(net).eval()
    example = torch.rand(1, 1, args.size, args.size) * 100

    print("Tracing...")
    with torch.no_grad():
        traced = torch.jit.trace(wrapper, example)
        reference = wrapper(example)

    print("Converting to Core ML...")
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="L", shape=example.shape)],
        outputs=[ct.TensorType(name="ab")],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.short_description = (
        f"Colorizes black-and-white photos ({args.model}, Zhang et al.). "
        "Input: L channel 0-100. Output: a/b channels.")
    mlmodel.author = "Richard Zhang et al. (github.com/richzhang/colorization), converted for RenewMyOldPhoto"
    mlmodel.license = "BSD 2-Clause"
    mlmodel.input_description["L"] = "Lightness (CIE L*, 0-100), 1x1xHxW"
    mlmodel.output_description["ab"] = "Predicted CIE a*/b* colour channels, 1x2xHxW"

    mlmodel.save(args.output)
    print(f"Saved {args.output}  (reference output range "
          f"{reference.min().item():.1f}...{reference.max().item():.1f})")

    # Core ML can only run predictions on macOS; elsewhere, conversion is enough.
    if sys.platform == "darwin":
        import numpy as np
        # Check with CPU+GPU, as the app runs it: on the Neural Engine this
        # model's output is far from PyTorch's, so the app avoids it.
        check = ct.models.MLModel(args.output, compute_units=ct.ComputeUnit.CPU_AND_GPU)
        prediction = check.predict({"L": example.numpy()})["ab"]
        diff = np.abs(prediction - reference.numpy()).mean()
        print(f"Checked on this Mac: mean difference from PyTorch = {diff:.3f}")


if __name__ == "__main__":
    main()
