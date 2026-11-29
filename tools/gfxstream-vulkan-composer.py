#!/usr/bin/env python3
"""Connect RenderControl to the pinned Vulkan-only renderer (no host GL).

Android's ranchu Vulkan ICD, gralloc and HWC still use RenderControl for
capability negotiation, buffers and composition. Upstream's Vulkan-only
Meson build links its decoder but gates dispatch and handlers on host GLES.
Keep the upstream common handlers and feature negotiation; explicitly reject
host-GL operations, which ANGLE-on-Vulkan never needs.
"""
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1]) / "host"

# Newer C++ standard libraries no longer supply these types transitively.
astc = root / "compressedTextureFormats/AstcCpuDecompressor.h"
astc_text = astc.read_text()
if "#include <cstdint>" not in astc_text:
    astc.write_text("#include <cstdint>\n" + astc_text)


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise SystemExit(f"unexpected pinned gfxstream source: {old[:80]}")
    return text.replace(old, new, 1)


def function_span(text, name):
    match = re.search(r"(?m)^(?:static )?[^\n({;=]+\b" + name + r"\([^;{]*\)\s*\{", text)
    if not match:
        raise SystemExit(f"missing pinned gfxstream function: {name}")
    start = match.end() - 1
    depth = 0
    # Ignore braces in C++ comments and quoted strings.
    tokens = re.finditer(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]', text[start:])
    for token in tokens:
        if token[0] == "{":
            depth += 1
        elif token[0] == "}":
            depth -= 1
            if depth == 0:
                return match.start(), start, start + token.end()
    raise SystemExit(f"unbalanced function: {name}")


def body(text, name, replacement):
    _, start, end = function_span(text, name)
    return text[:start] + "{\n" + replacement + "\n}" + text[end:]


# Generate a separate translation unit, leaving the GLES build intact.
text = (root / "RenderControl.cpp").read_text()
text = '#include "host-common/GfxstreamFatalError.h"\n#include <EGL/egl.h>\n#include <EGL/eglext.h>\n#include <cstdlib>\n' + text
for header in ("GLESVersionDetector.h", "OpenGLESDispatch/DispatchTables.h",
               "OpenGLESDispatch/EGLDispatch.h", "RenderThreadInfoGl.h"):
    text = text.replace(f'#include "{header}"\n', "")
text = re.sub(r"(?m)^using gl::.*;\n", "", text)
start, _, end = function_span(text, "maxVersionToFeatureString")
text = text[:start] + text[end:]

# These commands require host EGL/GLES. Fail explicitly if the guest is ever
# misconfigured to use them, instead of leaving a null handler or hanging.
for name in ("rcGetEGLVersion", "rcQueryEGLString", "rcGetNumConfigs", "rcGetConfigs",
             "rcChooseConfig", "rcCreateContext", "rcDestroyContext",
             "rcCreateWindowSurface", "rcDestroyWindowSurface", "rcSetWindowColorBuffer",
             "rcFlushWindowColorBuffer", "rcMakeCurrent", "rcBindTexture",
             "rcBindRenderbuffer", "rcCreateClientImage", "rcDestroyClientImage",
             "rcMakeCurrentAsync"):
    text = body(text, name, '    GFXSTREAM_ABORT(emugl::FatalError(emugl::ABORT_REASON_OTHER))\n'
                f'        << "{name} requires host GLES; use guest ANGLE on Vulkan.";\n    std::abort();')

# Preserve upstream protocol extension negotiation, excluding host GL queries.
_, start, end = function_span(text, "rcGetGLString")
fn = text[start:end]
a = fn.index("    RenderThreadInfoGl* const tInfo")
b = fn.index("    FrameBuffer* fb")
fn = fn[:a] + "    std::string glStr;\n\n" + fn[b:]
a = fn.index("    GLESDispatchMaxVersion maxVersion")
b = fn.index("    bool isChecksumEnabled")
fn = fn[:a] + fn[b:]
a = fn.index("    if (name == GL_EXTENSIONS) {\n        GLESDispatchMaxVersion guestExtVer")
b = fn.index("    int nextBufferSize")
fn = fn[:a] + fn[b:]
fn = fn.replace("bool syncBufferDataEnabled = true;", "bool syncBufferDataEnabled = false;")
text = text[:start] + fn + text[end:]
text = body(text, "shouldEnableAsyncSwap", "    return false; // No host EGL sync objects.")

# Vulkan composition is synchronous in the common FrameBuffer path. Return
# null EGL syncs, matching the existing Vulkan-only fence compatibility patch.
text = body(text, "rcCreateSyncKHR", "    if (outSync) *outSync = 0;\n    if (outSyncThread) *outSyncThread = 0;")
text = body(text, "rcClientWaitSyncKHR", "    return EGL_CONDITION_SATISFIED_KHR;")
text = body(text, "rcWaitSyncKHR", "    (void)handle;")
text = body(text, "rcDestroySyncKHR", "    return 0;")
text = body(text, "rcDestroySyncKHRAsync", "    (void)handle;")
text = body(text, "rcIsSyncSignaled", "    return 1;")
text = body(text, "rcTriggerWait", """    if (thread_ptr == 1) {
        SyncThread::get()->triggerWaitVk(reinterpret_cast<VkFence>(eglsync_ptr), timeline);
    } else if (thread_ptr == 2) {
        SyncThread::get()->triggerWaitVkQsri(reinterpret_cast<VkImage>(eglsync_ptr), timeline);
    } else if (emugl::emugl_sync_timeline_inc) {
        emugl::emugl_sync_timeline_inc(timeline, 1);
    }""")
generated = root / "RenderControlVulkan.cpp"
if not generated.exists() or generated.read_text() != text:
    generated.write_text(text)

meson = root / "meson.build"
text = meson.read_text()
marker = "if use_composer\n  subdir('renderControl_dec')"
if "RenderControlVulkan.cpp" not in text:
    text = replace_once(text, marker, """if use_composer and not use_gles
  files_lib_gfxstream_backend += files('RenderControlVulkan.cpp')
endif

""" + marker)
    # Composer types include Khronos EGL/GL headers even with no GL library.
    text = replace_once(text, "inc_include = include_directories()", "inc_include = include_directories('../common/opengl/include')")
    meson.write_text(text)

rt = root / "RenderThread.cpp"
text = rt.read_text()
if "indroid: composer dispatch without host GLES" not in text:
    text = replace_once(text, '#if GFXSTREAM_ENABLE_HOST_GLES\n#include "RenderControl.h"\n#endif', '#include "RenderControl.h"')
    text = replace_once(text, '    initRenderControlContext(&(tInfo->m_rcDec));\n#endif', '#endif\n    // indroid: composer dispatch without host GLES\n    initRenderControlContext(&(tInfo->m_rcDec));')
    text = replace_once(text, '#if GFXSTREAM_ENABLE_HOST_GLES\n            {\n                last = tInfo->m_rcDec.decode', '            {\n                last = tInfo->m_rcDec.decode')
    text = replace_once(text, '            }\n#endif\n\n            //\n            // try to process some of the command buffer using the Magma', '            }\n\n            //\n            // try to process some of the command buffer using the Magma')
    rt.write_text(text)

info = root / "RenderThreadInfo.h"
text = info.read_text()
if "indroid: composer state" not in text:
    text = replace_once(text, '#include "renderControl_dec/renderControl_dec.h"\n', "")
    text = replace_once(text, '#if GFXSTREAM_ENABLE_HOST_GLES\n#include "RenderThreadInfoGl.h"', '#include "renderControl_dec/renderControl_dec.h"\n#if GFXSTREAM_ENABLE_HOST_GLES\n#include "RenderThreadInfoGl.h"')
    text = replace_once(text, '#if GFXSTREAM_ENABLE_HOST_GLES\n    renderControl_decoder_context_t m_rcDec;', '    // indroid: composer state is also used by Vulkan-only guests.\n    renderControl_decoder_context_t m_rcDec;\n#if GFXSTREAM_ENABLE_HOST_GLES')
    info.write_text(text)

# Common Vulkan accessors were accidentally declared/defined in GLES guards.
fb = root / "FrameBuffer.h"
text = fb.read_text()
vk = "    vk::VkEmulation& getEmulationVk();\n    bool hasEmulationVk() const { return m_emulationVk != nullptr; }\n"
if "indroid: Vulkan accessors" not in text:
    text = replace_once(text, vk, "#endif  // indroid: Vulkan accessors are not GLES-only\n" + vk + "#if GFXSTREAM_ENABLE_HOST_GLES\n")
    fb.write_text(text)
fb = root / "FrameBuffer.cpp"
text = fb.read_text()
if "indroid: getEmulationVk" not in text:
    _, start, end = function_span(text, "FrameBuffer::getEmulationVk")
    start = text.rfind("\n", 0, start) + 1
    text = text[:start] + "#endif  // indroid: getEmulationVk is not GLES-only\n" + text[start:end] + "\n#if GFXSTREAM_ENABLE_HOST_GLES\n" + text[end:]
    fb.write_text(text)

compat = root / "GlesCompat.h"
text = compat.read_text()
text = re.sub(r"typedef (?:unsigned int|int32_t|void\*) (?:GLenum|EGLint|EGLNativeWindowType);\n", "", text)
if "#include <EGL/egl.h>" not in text:
    text = text.replace("#include <cstdint>", "#include <cstdint>\n#include <EGL/egl.h>\n#include <GLES/gl.h>")
if "isFormatSupported" not in text:
    text = replace_once(text, "    ~EmulationGl() {}\n", "    ~EmulationGl() {}\n    bool isFormatSupported(GLenum) { return false; }\n")
if compat.read_text() != text:
    compat.write_text(text)
