"""Einmaliger Entwicklungsschritt: big-lama.pt (TorchScript) -> Core ML.
Die fertige App braucht weder Python noch PyTorch.
Vorlage: https://github.com/Sanster/models/releases/download/add_big_lama/big-lama.pt
(MD5 e3aa4aaa15225a33ec84f9f4bc47e500). Getestet mit torch 2.15 und coremltools 9.0.
Aufruf: python convert_lama.py big-lama.pt LaMa.mlpackage [Kantenlänge] [16|32]
"""
import sys
import coremltools as ct
import torch

source, target = sys.argv[1:3]
size = int(sys.argv[3]) if len(sys.argv) > 3 else 768
bits = sys.argv[4] if len(sys.argv) > 4 else "16"
model = torch.jit.load(source, map_location="cpu").eval()
ml = ct.convert(
    model, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS13,
    inputs=[ct.TensorType("image", (1, 3, size, size)), ct.TensorType("mask", (1, 1, size, size))],
    outputs=[ct.TensorType("output")],
    compute_precision=ct.precision.FLOAT16 if bits == "16" else ct.precision.FLOAT32)
ml.short_description = "LaMa inpainting (big-lama), umgewandelt nach Core ML"
ml.save(target)
print("gespeichert", target)
