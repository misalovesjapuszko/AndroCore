// End-to-end RenderControl traffic over a real ASG, including Vulkan upload
// and frame delivery. Build/run with test-gfxstream-composer.sh.
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <vector>
#include <string>
#include "gfxstream/virtio-gpu-gfxstream-renderer.h"
#include "host-common/address_space_graphics_types.h"
#include "Hwc2.h"

static void check(bool ok, const char* message) {
    if (!ok) { std::fprintf(stderr, "FAIL: %s\n", message); std::exit(1); }
}
static std::atomic<bool> visible{false};
static void frame(uint32_t width, uint32_t height, const unsigned char* pixels) {
    if (width == 16 && height == 16 && pixels[0] == 25 && pixels[1] == 160 && pixels[2] == 75)
        visible = true;
}
extern "C" void indroid_set_frame_callback(void (*)(uint32_t, uint32_t, const unsigned char*));
static void fence(void*, stream_renderer_fence*) {}

int main() {
    const char* requestedIcd = std::getenv("ANDROID_EMU_VK_ICD");
    const bool expectMoltenVk = requestedIcd && std::string(requestedIcd) == "moltenvk";
    int cookie = 0;
    stream_renderer_param params[] = {{1, (uintptr_t)&cookie}, {2, (1u << 5) | (1u << 3)},
                                     {3, (uintptr_t)fence}, {4, 16}, {5, 16}};
    check(stream_renderer_init(params, 5) == 0, "renderer init");
    if (expectMoltenVk) {
        const char* selected = std::getenv("ANDROID_EMU_VK_ICD");
        check(selected && std::string(selected) == "moltenvk", "renderer cleared explicit MoltenVK selection");
        std::puts("GPU_MOLTENVK_SELECTION_OK");
    }
    indroid_set_frame_callback(frame);
    check(stream_renderer_context_create(1, 5, "smoke", 0) == 0, "context create");
    constexpr uint32_t bufferSize = 1 << 20;
    struct stream_renderer_create_blob blob{2, 1, 0, sizeof(asg_ring_storage) + bufferSize};
    check(stream_renderer_create_blob(1, 1, &blob, nullptr, 0, nullptr) == 0, "ASG blob");
    stream_renderer_ctx_attach_resource(1, 1);
    void* mapping = nullptr;
    uint64_t size = 0;
    check(stream_renderer_resource_map(1, &mapping, &size) == 0, "ASG map");
    auto submit = [](uint32_t opcode) {
        uint32_t words[] = {opcode, 1};
        stream_renderer_command cmd{};
        cmd.ctx_id = 1; cmd.cmd_size = sizeof(words); cmd.cmd = reinterpret_cast<uint8_t*>(words);
        check(stream_renderer_submit_cmd(&cmd) == 0, "ASG command");
    };
    submit(0x1001);
    auto context = asg_context_create(static_cast<char*>(mapping),
        static_cast<char*>(mapping) + sizeof(asg_ring_storage), bufferSize);
    auto send = [&](std::vector<uint32_t> words, bool handshake = false, bool batch = false) {
        const uint32_t bytes = words.size() * 4;
        if (!batch) words[1] = bytes;
        std::memcpy(context.buffer + (handshake ? 4 : 0), words.data(), bytes);
        if (handshake) std::memset(context.buffer, 0, 4); // RenderThread client flags.
        asg_type1_xfer transfer{0, bytes + (handshake ? 4u : 0u)};
        check(ring_buffer_write(context.to_host, &transfer, sizeof(transfer), 1) == 1, "ASG send");
        submit(0x1002);
    };
    auto read = [&](void* out, uint32_t bytes) {
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        auto& ring = context.from_host_large_xfer;
        while (ring_buffer_available_read(ring.ring, &ring.view) < bytes) {
            check(std::chrono::steady_clock::now() < deadline, "RenderControl reply timed out");
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        check(ring_buffer_view_read(ring.ring, &ring.view, out, bytes, 1) == 1, "ASG reply");
    };
    uint32_t result;
    send({10000, 0}, true); // rcGetRendererVersion: previously hangs without host GLES.
    read(&result, 4);
    check(result == 1, "renderer version");
    std::puts("GPU_RC_VERSION_OK");

    send({10069, 0, 0, 0}); // rcGetHostExtensionsString (size query).
    read(&result, 4);
    const int32_t required = -static_cast<int32_t>(result);
    check(required > 0 && required < 8192, "extension size");
    send({10069, 0, static_cast<uint32_t>(required), static_cast<uint32_t>(required)});
    std::vector<char> extensions(required + 4);
    read(extensions.data(), extensions.size());
    check(std::strstr(extensions.data(), "ANDROID_EMU_vulkan ") != nullptr, "Vulkan capability");
    check(std::strstr(extensions.data(), "ANDROID_EMU_host_composition_v2") != nullptr, "composition capability");
    std::puts("GPU_RC_EXTENSIONS_OK");

    send({10007, 0, 1}); // rcGetFBParam(FB_WIDTH).
    read(&result, 4);
    check(result == 16, "display width");
    send({10012, 0, 16, 16, 0x1908}); // rcCreateColorBuffer(GL_RGBA).
    read(&result, 4);
    check(result != 0, "color buffer create");
    uint32_t colorBuffer = result;
    send({10025, 0, colorBuffer}); // gralloc registers the buffer before use.
    read(&result, 4);
    check(result == 0, "color buffer open");
    // rcUpdateColorBuffer: CPU upload into the Vulkan color buffer.
    std::vector<uint32_t> upload{10024, 0, colorBuffer, 0, 0, 16, 16, 0x1908, 0x1401, 16*16*4};
    upload.resize(upload.size() + 16*16, 0xff4ba019);
    send(upload);
    read(&result, 4);
    check(result == 0, "Vulkan color buffer upload");
    // Post + following round-trip ensure the command has been consumed.
    send({10018, 12, colorBuffer, 10000, 8}, false, true);
    read(&result, 4);
    check(visible.load(), "visible Vulkan frame callback");
    std::puts("GPU_RC_VISIBLE_FRAME_OK");

    send({10012, 0, 16, 16, 0x1908});
    read(&result, 4);
    check(result != 0, "composition target");
    const uint32_t target = result;
    send({10025, 0, target});
    read(&result, 4);
    check(result == 0, "composition target open");
    constexpr uint32_t composeBytes = sizeof(gfxstream::ComposeDevice_v2) + sizeof(gfxstream::ComposeLayer);
    std::vector<uint32_t> compose(4 + composeBytes / 4);
    compose[0] = 10037; compose[2] = composeBytes; compose[3] = composeBytes;
    auto* device = reinterpret_cast<gfxstream::ComposeDevice_v2*>(compose.data() + 4);
    device->version = 2; device->targetHandle = target; device->numLayers = 1;
    auto& layer = device->layer[0];
    layer.cbHandle = colorBuffer; layer.composeMode = gfxstream::HWC2_COMPOSITION_DEVICE;
    layer.displayFrame = {0, 0, 16, 16}; layer.crop = {0, 0, 16, 16};
    layer.blendMode = gfxstream::HWC2_BLEND_MODE_NONE; layer.alpha = 1.0f;
    visible = false;
    send(compose);
    read(&result, 4);
    check(result == 1 && visible.load(), "Vulkan HWC composition frame");
    // Android 13 asks for a retire fence after synchronous Vulkan composition.
    send({10029, 0, 0x30f9, 0, 0, 1, 8, 8});
    uint64_t sync[2] = {1, 1};
    read(sync, sizeof(sync));
    check(sync[0] == 0 && sync[1] == 0, "Vulkan-only null EGL retire fence");
    std::puts("GPU_RC_COMPOSE_AND_FENCE_OK");
    // ASG lifetime and backing are owned by gfxstream through teardown.
    stream_renderer_teardown();
}
