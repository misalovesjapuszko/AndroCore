// Copyright 2026 AndroCore contributors
// SPDX-License-Identifier: Apache-2.0
#include "gfxstream-metal-image-import.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

static void check(bool ok, const char* message) {
    if (!ok) { std::fprintf(stderr, "FAIL: %s\n", message); std::exit(1); }
}
template<class T> static T handle(uintptr_t value) { return reinterpret_cast<T>(value); }
static const auto device = handle<VkDevice>(1);
static const auto hostImage = handle<VkImage>(2);
static const auto guestImage = handle<VkImage>(3);
static const auto nativeMemory = handle<VkDeviceMemory>(4);
static void* const heap = reinterpret_cast<void*>(5);
static VkImage dedicatedImage;
static int allocations, binds, frees;
static VkResult allocateResult = VK_SUCCESS, bindResult = VK_SUCCESS;
static void* expectedAllocatorData;

static void checkAllocator(const VkAllocationCallbacks* allocator) {
    check(expectedAllocatorData ? allocator && allocator->pUserData == expectedAllocatorData
                                : allocator == nullptr, "allocation callbacks preserved");
}
static VKAPI_ATTR VkResult VKAPI_CALL allocate(VkDevice d, const VkMemoryAllocateInfo* info,
                                              const VkAllocationCallbacks* allocator,
                                              VkDeviceMemory* memory) {
    ++allocations;
    check(d == device, "guest device used for allocation");
    checkAllocator(allocator);
    check(info->allocationSize == 65536 && info->memoryTypeIndex == 2, "heap allocation properties");
    auto* dedicated = static_cast<const VkMemoryDedicatedAllocateInfo*>(info->pNext);
    check(dedicated && dedicated->sType == VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO,
          "dedicated allocation present");
    check(dedicated->image == guestImage && !dedicated->buffer, "dedication targets guest image");
    auto* imported = static_cast<const VkImportMemoryMetalHandleInfoEXT*>(dedicated->pNext);
    check(imported && imported->sType == VK_STRUCTURE_TYPE_IMPORT_MEMORY_METAL_HANDLE_INFO_EXT,
          "Metal heap import present");
    check(imported->handle == heap && imported->handleType == VK_EXTERNAL_MEMORY_HANDLE_TYPE_MTLHEAP_BIT_EXT,
          "same shared heap imported");
    check(!imported->pNext, "allocation chain terminates");
    if (allocateResult != VK_SUCCESS) return allocateResult;
    dedicatedImage = dedicated->image;
    *memory = nativeMemory;
    return VK_SUCCESS;
}
static VKAPI_ATTR VkResult VKAPI_CALL bindImage(VkDevice d, VkImage image, VkDeviceMemory memory,
                                               VkDeviceSize offset) {
    ++binds;
    check(d == device && memory == nativeMemory && offset == 0, "native image bind parameters");
    if (image != dedicatedImage) return VK_ERROR_OUT_OF_DEVICE_MEMORY;
    return bindResult;
}
static VKAPI_ATTR void VKAPI_CALL freeMemory(VkDevice d, VkDeviceMemory memory,
                                            const VkAllocationCallbacks* allocator) {
    check(d == device && memory == nativeMemory, "free imported memory on guest device");
    checkAllocator(allocator);
    ++frees;
}
static VkResult bind(IndroidMetalImageImport& imported, VkImage image = guestImage,
                     VkDeviceSize offset = 0) {
    return imported.bind(device, image, offset, 65536, 2, allocate, bindImage, freeMemory);
}

int main() {
    // Reproduce MoltenVK's rejection of the old host-ColorBuffer fallback.
    dedicatedImage = hostImage;
    check(bindImage(device, guestImage, nativeMemory, 0) == VK_ERROR_OUT_OF_DEVICE_MEMORY,
          "driver rejects another image's dedicated memory");

    IndroidMetalImageImport imported(heap, nullptr);
    imported.release(device, freeMemory);
    check(frees == 0 && allocations == 0, "unused import needs no dedicated allocation");
    check(bind(imported, guestImage, 64) == VK_ERROR_INVALID_EXTERNAL_HANDLE, "reject nonzero dedicated offset");
    check(bind(imported, VK_NULL_HANDLE) == VK_ERROR_INVALID_EXTERNAL_HANDLE, "reject null image");
    check(allocations == 0, "invalid binds allocate nothing");

    allocateResult = VK_ERROR_OUT_OF_DEVICE_MEMORY;
    check(bind(imported) == allocateResult, "allocation failure propagated");
    check(frees == 0 && binds == 1, "failed allocation is never bound or freed");
    allocateResult = VK_SUCCESS;
    bindResult = VK_ERROR_DEVICE_LOST;
    check(bind(imported) == bindResult && frees == 1, "failed bind releases allocation");
    bindResult = VK_SUCCESS;
    check(bind(imported) == VK_SUCCESS, "retry dedicates memory to correct image");
    check(allocations == 3, "one allocation per attempt");
    check(bind(imported) == VK_SUCCESS && allocations == 3, "same-image bind reuses import");
    check(bind(imported, hostImage) == VK_ERROR_INVALID_EXTERNAL_HANDLE && allocations == 3,
          "dedicated import cannot be reused for a different image");
    imported.release(device, freeMemory);
    imported.release(device, freeMemory);
    check(frees == 2, "successful allocation released exactly once");

    VkAllocationCallbacks callbacks{};
    callbacks.pUserData = reinterpret_cast<void*>(6);
    expectedAllocatorData = callbacks.pUserData;
    IndroidMetalImageImport custom(heap, &callbacks);
    callbacks.pUserData = nullptr; // The caller's stack struct need not outlive allocation.
    check(bind(custom) == VK_SUCCESS, "copied allocation callbacks");
    custom.release(device, freeMemory);
    check(frees == 3, "custom-allocator allocation released");
    std::puts("GPU_METAL_DEDICATED_IMAGE_IMPORT_OK");
}
