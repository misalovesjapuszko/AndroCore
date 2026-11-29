// Copyright 2026 AndroCore contributors
// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <vulkan/vulkan.h>
#include <optional>

// Android 13 omits the dedicated image when importing an AHardwareBuffer.
// Keep the original heap import alive for ownership/mapping, then import the
// same heap with the actual destination image when vkBindImageMemory arrives.
class IndroidMetalImageImport {
public:
    IndroidMetalImageImport(MTLResource_id heap, const VkAllocationCallbacks* allocator)
        : mHeap(heap) {
        if (allocator) mAllocator = *allocator;
    }

    VkResult bind(VkDevice device, VkImage image, VkDeviceSize offset,
                  VkDeviceSize size, uint32_t memoryType,
                  PFN_vkAllocateMemory allocate, PFN_vkBindImageMemory bindImage,
                  PFN_vkFreeMemory freeMemory) {
        if (!image || offset != 0 || (mMemory && image != mImage)) {
            return VK_ERROR_INVALID_EXTERNAL_HANDLE;
        }
        if (mMemory) return bindImage(device, image, mMemory, 0);

        VkImportMemoryMetalHandleInfoEXT importInfo{};
        importInfo.sType = VK_STRUCTURE_TYPE_IMPORT_MEMORY_METAL_HANDLE_INFO_EXT;
        importInfo.handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_MTLHEAP_BIT_EXT;
        importInfo.handle = mHeap;
        VkMemoryDedicatedAllocateInfo dedicated{};
        dedicated.sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO;
        dedicated.pNext = &importInfo;
        dedicated.image = image;
        VkMemoryAllocateInfo info{};
        info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
        info.pNext = &dedicated;
        info.allocationSize = size;
        info.memoryTypeIndex = memoryType;

        VkDeviceMemory memory = VK_NULL_HANDLE;
        VkResult result = allocate(device, &info, allocator(), &memory);
        if (result != VK_SUCCESS) return result;
        result = bindImage(device, image, memory, 0);
        if (result != VK_SUCCESS) {
            freeMemory(device, memory, allocator());
            return result;
        }
        mMemory = memory;
        mImage = image;
        return VK_SUCCESS;
    }

    void release(VkDevice device, PFN_vkFreeMemory freeMemory) {
        if (mMemory) freeMemory(device, mMemory, allocator());
        mMemory = VK_NULL_HANDLE;
        mImage = VK_NULL_HANDLE;
    }

private:
    const VkAllocationCallbacks* allocator() const {
        return mAllocator ? &*mAllocator : nullptr;
    }
    MTLResource_id mHeap;
    std::optional<VkAllocationCallbacks> mAllocator;
    VkDeviceMemory mMemory = VK_NULL_HANDLE;
    VkImage mImage = VK_NULL_HANDLE;
};
