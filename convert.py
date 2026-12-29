import onnx
from onnx import helper
from rknn.api import RKNN

model = onnx.load('/models/quartznet15x5-en/model.onnx')
graph = model.graph

# Ghost Story pads each 38 s window by 256 samples on each side.
# Keep normalization and the final dilated convolution (86-sample padding,
# beyond the RK3588 register limit) in the original floating-point graph.
signal = helper.make_tensor_value_info('signal', 1, [1, 1, 608512])
mel = helper.make_tensor_value_info('audio_signal', 1, [1, 64, 3801])
encoded = helper.make_tensor_value_info('encoder.15.relu.out', 1, [1, 512, 1901])
for name, nodes, source, target in [
    ('front', graph.node[:20], signal, mel),
    ('body', graph.node[20:-8], mel, encoded),
    ('tail', graph.node[-8:], encoded, graph.output[0]),
]:
    used = {key for node in nodes for key in node.input}
    weights = [w for w in graph.initializer if w.name in used]
    part = helper.make_graph(nodes, name, [source], [target], weights)
    submodel = helper.make_model(part, opset_imports=model.opset_import, ir_version=model.ir_version)
    onnx.checker.check_model(submodel)
    onnx.save(submodel, name + '.onnx')

compiler = RKNN()
if (compiler.config(target_platform='rk3588') or compiler.load_onnx(model='body.onnx')
        or compiler.build(do_quantization=False) or compiler.export_rknn('body.rknn')):
    raise SystemExit('RKNN conversion failed')
compiler.release()
