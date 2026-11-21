#!/usr/bin/env python3
"""Compare a device's Vulkan capabilities against what Minecraft 26.x needs.

Input: the JSON printed by `adb shell cmd gpu vkjson` (or any vkjson dump).

  adb shell 'cmd gpu vkjson' > vk.json && ./vkcheck.py vk.json

Verdict:
  A  the device can run Minecraft's native Vulkan backend
  B  Vulkan is not enough for MC, but Mesa/Zink can provide OpenGL 3.3+
  C  neither; Minecraft 26.x cannot run on this device

The B check is a heuristic for Zink's *base* requirements as of Mesa 23.x
(the version FCL ships). Zink on newer Mesa needs more extensions, and only a
real run tells you the GL version.
"""
import json
import sys

# com/mojang/renderpearl/backend/vulkan/VulkanFeatureSets.REQUIRED_FEATURESET
MC_EXTENSIONS = [
    "VK_KHR_dynamic_rendering",
    "VK_KHR_push_descriptor",
    "VK_KHR_synchronization2",
    "VK_EXT_vertex_attribute_divisor",
    "VK_KHR_swapchain",
]
MC_FEATURES = [
    ("VkPhysicalDeviceFeatures", "multiDrawIndirect"),
    ("VkPhysicalDeviceFeatures", "drawIndirectFirstInstance"),
    ("VkPhysicalDeviceFeatures", "samplerAnisotropy"),
    ("shaderDrawParameterFeatures", "shaderDrawParameters"),
    ("core12", "timelineSemaphore"),
    ("core12", "hostQueryReset"),
    ("core13", "synchronization2"),
    ("core13", "dynamicRendering"),
]  # + vertexAttributeInstanceRateDivisor, which rides on the EXT above

# Mesa 23.x zink refuses to start without these (see the runtime warning).
ZINK_BASE_FEATURES = ["logicOp", "fillModeNonSolid", "shaderClipDistance"]
ZINK_EXTENSIONS = [
    "VK_KHR_maintenance1",
    "VK_EXT_transform_feedback",
    "VK_EXT_custom_border_color",
    "VK_EXT_descriptor_indexing",
]


def feature(dev, group, name):
    if group == "VkPhysicalDeviceFeatures":
        return dev.get("features", {}).get(name)
    node = dev.get(group)
    if isinstance(node, dict):
        return node.get("features", node).get(name)
    return None


def main(path):
    data = json.load(open(path))
    dev = data["devices"][0]
    props = dev.get("properties", {})
    exts = {e["extensionName"] for e in dev.get("extensions", [])}
    api = int(props.get("apiVersion", 0))

    print(f"device      : {props.get('deviceName')}")
    print(f"vulkan      : {(api >> 22) & 0x7f}.{(api >> 12) & 0x3ff}.{api & 0xfff}")
    print()
    missing_ext = [e for e in MC_EXTENSIONS if e not in exts]
    missing_feat = [n for g, n in MC_FEATURES if feature(dev, g, n) != 1.0]
    print("Minecraft Vulkan required:")
    for e in MC_EXTENSIONS:
        print(f"  {'OK  ' if e not in missing_ext else 'MISS'} {e}")
    for g, n in MC_FEATURES:
        print(f"  {'OK  ' if n not in missing_feat else 'MISS'} {n}")
    if feature(dev, "vertexAttributeDivisorFeatures", "vertexAttributeInstanceRateDivisor") != 1.0:
        print("  MISS vertexAttributeInstanceRateDivisor")

    if not missing_ext and not missing_feat:
        print("\nVERDICT A: Minecraft native Vulkan should work")
        return

    zink_missing = [n for n in ZINK_BASE_FEATURES if feature(dev, "features", n) != 1.0]
    zink_missing += [e for e in ZINK_EXTENSIONS if e not in exts]
    if not zink_missing:
        print("\nVERDICT B: no MC Vulkan, but Mesa/Zink can provide OpenGL 3.3+")
        print("          (GL version Zink reaches depends on the Mesa build)")
    else:
        print("\nVERDICT C: this device can run neither; MC 26.x is out")
        print("          missing for Zink: " + ", ".join(zink_missing))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "-")
