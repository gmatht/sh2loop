//! fb_draw — offscreen graphics dispatch for the fb0 fragment leg.
//!
//! ## Need
//!
//! `fb_frag` emits static GLSL450 vertex+fragment pairs for the
//! `fb_blocks` and `fb_overlay` device draws, but nothing
//! dispatched them: `vkffi` binds only the compute subset, and the
//! `_sh_gpu_*` host split in `docs/BASH-O4.md` §4.4 is specified but
//! unbuilt. This module is the host half for the fragment leg: an
//! offscreen render pass (color + depth, no surface, no swapchain)
//! that draws the `blocks` and `overlay` pipelines into images and
//! reads the pixels back to the host.
//!
//! ## What it does per frame
//!
//! ```text
//! blocks   CubeRec SSBO + atlas sampler → color+depth images
//! overlay  OvRec SSBO (+ same atlas)   → color image (src-alpha blend)
//! readback color image → RGBA8 host pixels
//! ```
//!
//! Push constants (`cam0/cam1/cfg`), descriptor bindings (0 = blocks
//! SSBO, 1 = atlas `sampler2DArray`, 2 = overlay SSBO), and the crack-
//! in-atlas-layer-9 rule all follow `fb_frag`'s contract exactly.
//!
//! ## What it does NOT do
//!
//! Presentation (no swapchain — `fb_present` in `fbdev.c` owns the
//! window/mmap/PPM backends), texture upload from game assets (the
//! caller supplies atlas texels), payload parsing (the caller packs
//! `CubeRec`/`OvRec` records), or the C-backend `_sh_gpu_*` call-site
//! emission (still M3-remaining). Host-visible coherent memory
//! throughout (v1 — device-local + staging is P3, same as compute).

use std::ffi::{c_void, CString};
use std::ptr;

use crate::fb_program_gen::{
    CUBE_I, CUBE_P, CUBE_SHADE, CUBE_UV, FB_PROG_PROJ_XDEN, FB_PROG_PROJ_XNUM,
    FB_PROG_PROJ_YDEN, FB_PROG_PROJ_YNUM, FB_PROG_PROJ_Z_DIV, FB_PROG_THIN_Y,
};
use crate::vkffi::{
    self, OpenDevice, VkBuffer, VkCommandBuffer, VkCommandPool, VkDescriptorPool, VkDescriptorSet,
    VkDescriptorSetLayout, VkDevice, VkDeviceMemory, VkFence, VkPhysicalDevice,
    VkPipeline, VkPipelineLayout, VkQueue, VkResult, VkShaderModule, VkShaderModuleCreateInfo,
};

// ---- local handles ----------------------------------------------------

pub(crate) type VkImage = u64;
pub(crate) type VkImageView = u64;
pub(crate) type VkSampler = u64;
pub(crate) type VkRenderPass = u64;
pub(crate) type VkFramebuffer = u64;

// ---- sType values (vulkan_core.h, verified by /tmp/vk_sizes) ----------

const STYPE_IMAGE_CREATE_INFO: u32 = 14;
const STYPE_IMAGE_VIEW_CREATE_INFO: u32 = 15;
const STYPE_SHADER_STAGE_CREATE_INFO: u32 = 18;
const STYPE_VERTEX_INPUT_CREATE_INFO: u32 = 19;
const STYPE_INPUT_ASSEMBLY_CREATE_INFO: u32 = 20;
const STYPE_VIEWPORT_CREATE_INFO: u32 = 22;
const STYPE_RASTER_CREATE_INFO: u32 = 23;
const STYPE_MULTISAMPLE_CREATE_INFO: u32 = 24;
const STYPE_DEPTH_STENCIL_CREATE_INFO: u32 = 25;
const STYPE_COLOR_BLEND_CREATE_INFO: u32 = 26;
const STYPE_GRAPHICS_PIPELINE_CREATE_INFO: u32 = 28;
const STYPE_SAMPLER_CREATE_INFO: u32 = 31;
const STYPE_FRAMEBUFFER_CREATE_INFO: u32 = 37;
const STYPE_RENDER_PASS_CREATE_INFO: u32 = 38;
const STYPE_RENDER_PASS_BEGIN_INFO: u32 = 43;
const STYPE_IMAGE_BARRIER: u32 = 45;

// ---- enums (vulkan_core.h) --------------------------------------------

use crate::vkffi::QUEUE_GRAPHICS_BIT;
const FORMAT_RGBA8: u32 = 37; // VK_FORMAT_R8G8B8A8_UNORM
const FORMAT_D32: u32 = 126; // VK_FORMAT_D32_SFLOAT
const FORMAT_BGRA8: u32 = 44;
const FINALIZE_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/composite.vert.spv"));
const FINALIZE_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/finalize.frag.spv")); // VK_FORMAT_B8G8R8A8_UNORM (memory B,G,R,X)
/// Straight blit (no 180 flip). Used for WSI present when color_img already
/// contains fb0-oriented CPU-composited BGRX (upload_bgrx_to_color path).
const FINALIZE_NOFLIP_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/composite.frag.spv"));
const IMAGE_TYPE_2D: u32 = 1;
const VIEW_TYPE_2D: u32 = 1;
const VIEW_TYPE_2D_ARRAY: u32 = 5;
const TILING_OPTIMAL: u32 = 0;
const TILING_LINEAR: u32 = 1;
const SHARING_EXCLUSIVE: u32 = 0;
const LAYOUT_UNDEFINED: u32 = 0;
const LAYOUT_COLOR_OPTIMAL: u32 = 2;
const LAYOUT_DEPTH_OPTIMAL: u32 = 3;
const LAYOUT_TRANSFER_SRC: u32 = 6;
const LAYOUT_READ_ONLY: u32 = 5;
const LAYOUT_TRANSFER_DST: u32 = 7;
const ASPECT_COLOR: u32 = 1;
const ASPECT_DEPTH: u32 = 2;
const USAGE_TRANSFER_SRC: u32 = 1;
const USAGE_TRANSFER_DST: u32 = 2;
const USAGE_SAMPLED: u32 = 4;
const USAGE_COLOR_ATTACH: u32 = 16;
const USAGE_DEPTH_ATTACH: u32 = 32;
const BUFFER_USAGE_TRANSFER_SRC: u32 = 1;
const BUFFER_USAGE_TRANSFER_DST: u32 = 2;
const BUFFER_USAGE_STORAGE: u32 = 0x20;
// NOTE: lavapipe reports HOST_VISIBLE=2/COHERENT=4 (vulkan_core.h), NOT
// 1/2. vkffi.rs hardcodes 1/2, which happens to select nothing on
// lavapipe's types... yet compute works because lavapipe's type 0
// carries flags 15 (all bits). Do NOT copy vkffi's constants: use the
// header values below (verified by /tmp/vk_sizes ENUM dump).
const MEM_DEVICE_LOCAL_BIT: u32 = 1;
const MEM_HOST_VISIBLE_BIT: u32 = 2;
const MEM_HOST_COHERENT_BIT: u32 = 4;
const MEM_HOST_CACHED_BIT: u32 = 8;
const DESC_STORAGE_BUFFER: u32 = 7;
const DESC_COMBINED_SAMPLER: u32 = 1;
const STAGE_VERTEX: u32 = 0x1;
const STAGE_GEOMETRY: u32 = 0x8;
const STAGE_FRAGMENT: u32 = 0x10;
const BIND_GRAPHICS: u32 = 0;
const TOPO_TRIANGLE_LIST: u32 = 3;
const POLYGON_FILL: u32 = 0;
const CULL_NONE: u32 = 0;
const FRONT_CCW: u32 = 0;
#[allow(dead_code)]
const COMPARE_LESS: u32 = 1;
const LOAD_LOAD: u32 = 0;
const LOAD_CLEAR: u32 = 1;
const LOAD_DONT_CARE: u32 = 2;
const STORE_STORE: u32 = 0;
const STORE_DONT_CARE: u32 = 1;
const BLEND_SRC_ALPHA: u32 = 6;
const BLEND_ONE_MINUS_SRC_ALPHA: u32 = 7;
const BLEND_ONE: u32 = 1;
const BLEND_ZERO: u32 = 0;
const BLEND_ADD: u32 = 0;
const COLOR_R_BIT: u32 = 1;
const COLOR_G_BIT: u32 = 2;
const COLOR_B_BIT: u32 = 4;
const COLOR_A_BIT: u32 = 8;
const FILTER_NEAREST: u32 = 0;
const FILTER_LINEAR: u32 = 1;
const MIPMAP_NEAREST: u32 = 0;
const ADDRESS_CLAMP: u32 = 2;
const ADDRESS_REPEAT: u32 = 0;
const ACCESS_COLOR_WRITE: u32 = 256;
const ACCESS_DEPTH_WRITE: u32 = 1024;
const ACCESS_TRANSFER_READ: u32 = 2048;
const ACCESS_TRANSFER_WRITE: u32 = 4096;
const ACCESS_SHADER_READ: u32 = 32;
const STAGE_TOP: u32 = 1;
const STAGE_COLOR_OUTPUT: u32 = 1024;
const STAGE_TRANSFER: u32 = 4096;
const STAGE_FRAG_SHADER: u32 = 128;
const SUBPASS_EXTERNAL: i32 = -1;
const CONTENTS_INLINE: u32 = 0;
const CMD_ONE_TIME: u32 = 1;
const SWIZZLE_IDENTITY: u32 = 0;

// ---- structs (C layout, sizes verified by /tmp/vk_sizes) --------------

#[repr(C)]
#[derive(Clone, Copy)]
struct VkExtent2D {
    width: u32,
    height: u32,
}

#[repr(C)]
struct VkExtent3D {
    width: u32,
    height: u32,
    depth: u32,
}

#[repr(C)]
struct VkOffset3D {
    x: i32,
    y: i32,
    z: i32,
}

#[repr(C)]
struct VkImageSubLayers {
    aspect_mask: u32,
    mip_level: u32,
    base_array_layer: u32,
    layer_count: u32,
} // 16

#[repr(C)]
struct VkImageCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    image_type: u32,
    format: u32,
    extent: VkExtent3D,
    mip_levels: u32,
    array_layers: u32,
    samples: u32,
    tiling: u32,
    usage: u32,
    sharing_mode: u32,
    queue_family_index_count: u32,
    p_queue_family_indices: *const u32,
    initial_layout: u32,
} // 88

#[repr(C)]
struct VkComponentMapping {
    r: u32,
    g: u32,
    b: u32,
    a: u32,
} // 16

#[repr(C)]
#[derive(Clone, Copy)]
struct VkImageSubRange {
    aspect_mask: u32,
    base_mip_level: u32,
    level_count: u32,
    base_array_layer: u32,
    layer_count: u32,
} // 20

#[repr(C)]
struct VkImageViewCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    image: VkImage,
    view_type: u32,
    format: u32,
    components: VkComponentMapping,
    subresource_range: VkImageSubRange,
} // 80

#[repr(C)]
struct VkSamplerCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    mag_filter: u32,
    min_filter: u32,
    mipmap_mode: u32,
    address_u: u32,
    address_v: u32,
    address_w: u32,
    mip_lod_bias: f32,
    anisotropy_enable: u32,
    max_anisotropy: f32,
    compare_enable: u32,
    compare_op: u32,
    min_lod: f32,
    max_lod: f32,
    border_color: u32,
    unnormalized_coordinates: u32,
} // 80

#[repr(C)]
struct VkAttachmentDesc {
    flags: u32,
    format: u32,
    samples: u32,
    load_op: u32,
    store_op: u32,
    stencil_load_op: u32,
    stencil_store_op: u32,
    initial_layout: u32,
    final_layout: u32,
} // 36

#[repr(C)]
struct VkAttachmentRef {
    attachment: u32,
    layout: u32,
} // 8

#[repr(C)]
struct VkSubpassDesc {
    flags: u32,
    pipeline_bind_point: u32,
    input_attachment_count: u32,
    p_input_attachments: *const VkAttachmentRef,
    color_attachment_count: u32,
    p_color_attachments: *const VkAttachmentRef,
    p_resolve_attachments: *const VkAttachmentRef,
    p_depth_stencil_attachment: *const VkAttachmentRef,
    preserve_attachment_count: u32,
    p_preserve_attachments: *const u32,
} // 72

#[repr(C)]
struct VkSubpassDep {
    src_subpass: u32,
    dst_subpass: u32,
    src_stage_mask: u32,
    dst_stage_mask: u32,
    src_access_mask: u32,
    dst_access_mask: u32,
    dependency_flags: u32,
} // 28

#[repr(C)]
struct VkRenderPassCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    attachment_count: u32,
    p_attachments: *const VkAttachmentDesc,
    subpass_count: u32,
    p_subpasses: *const VkSubpassDesc,
    dependency_count: u32,
    p_dependencies: *const VkSubpassDep,
} // 64

#[repr(C)]
struct VkFramebufferCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    render_pass: VkRenderPass,
    attachment_count: u32,
    p_attachments: *const VkImageView,
    width: u32,
    height: u32,
    layers: u32,
} // 64

#[repr(C)]
struct VkVertexBindingDesc {
    binding: u32,
    stride: u32,
    input_rate: u32,
} // 12

#[repr(C)]
struct VkVertexAttrDesc {
    location: u32,
    binding: u32,
    format: u32,
    offset: u32,
} // 16

/// Device vertex-stream layout for generated bridge stages: one
/// interleaved buffer, `aPosition`(vec3) @0, `aShade`(vec3) @12,
/// `aUv`(vec2) @24 — the same attributes the blocks pipeline's
/// shader consumes from its records.
const STAGE_STRIDE: u32 = 32;
const FMT_VEC3: u32 = 106; // VK_FORMAT_R32G32B32_SFLOAT
const FMT_VEC2: u32 = 103; // VK_FORMAT_R32G32_SFLOAT

// WITHOUT this `repr(C)` Rust reorders the struct by field size
// (sType@24, pBindings@8, size 40); the driver then reads a count and a
// pointer from the wrong offsets and faults inside
// vkCreateGraphicsPipelines. Found by the layout test below.
#[repr(C)]
struct VkVertexInputCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    binding_count: u32,
    p_bindings: *const c_void,
    attribute_count: u32,
    p_attributes: *const c_void,
} // 48

#[repr(C)]
struct VkInputAssemblyCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    topology: u32,
    primitive_restart_enable: u32,
} // 32

#[repr(C)]
struct VkViewport {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    min_depth: f32,
    max_depth: f32,
} // 24

#[repr(C)]
struct VkOffset2D {
    x: i32,
    y: i32,
} // 8

#[repr(C)]
struct VkRect2D {
    offset: VkOffset2D,
    extent: VkExtent2D,
} // 16

#[repr(C)]
struct VkViewportCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    viewport_count: u32,
    p_viewports: *const VkViewport,
    scissor_count: u32,
    p_scissors: *const VkRect2D,
} // 48

#[repr(C)]
struct VkRasterCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    depth_clamp_enable: u32,
    rasterizer_discard_enable: u32,
    polygon_mode: u32,
    cull_mode: u32,
    front_face: u32,
    depth_bias_enable: u32,
    depth_bias_constant_factor: f32,
    depth_bias_clamp: f32,
    depth_bias_slope_factor: f32,
    line_width: f32,
} // 64

#[repr(C)]
struct VkMultisampleCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    rasterization_samples: u32,
    sample_shading_enable: u32,
    min_sample_shading: f32,
    p_sample_mask: *const u32,
    alpha_to_coverage_enable: u32,
    alpha_to_one_enable: u32,
} // 48

#[repr(C)]
#[derive(Clone, Copy)]
struct VkStencilOpState {
    fail_op: u32,
    pass_op: u32,
    depth_fail_op: u32,
    compare_op: u32,
    compare_mask: u32,
    write_mask: u32,
    reference: u32,
} // 28

#[repr(C)]
struct VkDepthStencilCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    depth_test_enable: u32,
    depth_write_enable: u32,
    depth_compare_op: u32,
    depth_bounds_test_enable: u32,
    stencil_test_enable: u32,
    front: VkStencilOpState,
    back: VkStencilOpState,
    min_depth_bounds: f32,
    max_depth_bounds: f32,
} // 104

#[repr(C)]
struct VkBlendAttachment {
    blend_enable: u32,
    src_color_blend_factor: u32,
    dst_color_blend_factor: u32,
    color_blend_op: u32,
    src_alpha_blend_factor: u32,
    dst_alpha_blend_factor: u32,
    alpha_blend_op: u32,
    color_write_mask: u32,
} // 32

#[repr(C)]
struct VkColorBlendCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    logic_op_enable: u32,
    logic_op: u32,
    attachment_count: u32,
    p_attachments: *const VkBlendAttachment,
    blend_constants: [f32; 4],
} // 56

#[repr(C)]
struct VkPushRange {
    stage_flags: u32,
    offset: u32,
    size: u32,
} // 12

#[repr(C)]
struct VkStageInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    stage: u32,
    module: VkShaderModule,
    p_name: *const std::ffi::c_char,
    p_specialization_info: *const c_void,
} // 48

#[repr(C)]
struct VkGraphicsPipelineCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    stage_count: u32,
    p_stages: *const VkStageInfo,
    p_vertex_input_state: *const VkVertexInputCreateInfo,
    p_input_assembly_state: *const VkInputAssemblyCreateInfo,
    p_tessellation_state: *const c_void,
    p_viewport_state: *const VkViewportCreateInfo,
    p_rasterization_state: *const VkRasterCreateInfo,
    p_multisample_state: *const VkMultisampleCreateInfo,
    p_depth_stencil_state: *const VkDepthStencilCreateInfo,
    p_color_blend_state: *const VkColorBlendCreateInfo,
    p_dynamic_state: *const c_void,
    layout: VkPipelineLayout,
    render_pass: VkRenderPass,
    subpass: u32,
    base_handle: VkPipeline,
    base_index: i32,
} // 144

#[repr(C)]
struct VkClearValue {
    color: [f32; 4],
} // 16 (union — color float[4] covers depth/stencil use)

#[repr(C)]
struct VkClearAttachment {
    aspect_mask: u32,
    color_attachment: u32,
    clear_value: VkClearValue,
}

#[repr(C)]
struct VkImageSubresource {
    aspect_mask: u32,
    mip_level: u32,
    array_layer: u32,
}

#[repr(C)]
struct VkSubresourceLayout {
    offset: u64,
    size: u64,
    row_pitch: u64,
    array_pitch: u64,
    depth_pitch: u64,
}

#[repr(C)]
struct VkClearRect {
    rect: VkRect2D,
    base_array_layer: u32,
    layer_count: u32,
}

#[repr(C)]
struct VkRenderPassBeginInfo {
    s_type: u32,
    p_next: *const c_void,
    render_pass: VkRenderPass,
    framebuffer: VkFramebuffer,
    render_area: VkRect2D,
    clear_value_count: u32,
    p_clear_values: *const VkClearValue,
} // 64

#[repr(C)]
struct VkImageBarrier {
    s_type: u32,
    p_next: *const c_void,
    src_access_mask: u32,
    dst_access_mask: u32,
    old_layout: u32,
    new_layout: u32,
    src_queue_family_index: u32,
    dst_queue_family_index: u32,
    image: VkImage,
    subresource_range: VkImageSubRange,
} // 72

#[repr(C)]
struct VkBufferImageCopy {
    buffer_offset: u64,
    buffer_row_length: u32,
    buffer_image_height: u32,
    image_subresource: VkImageSubLayers,
    image_offset: VkOffset3D,
    image_extent: VkExtent3D,
} // 56

#[repr(C)]
struct VkDescriptorImageInfo {
    sampler: VkSampler,
    image_view: VkImageView,
    image_layout: u32,
} // 24

fn vk_ok(what: &str, rc: VkResult) -> Result<(), String> {
    if rc == vkffi::VK_SUCCESS {
        Ok(())
    } else {
        Err(format!("vulkan {what} failed: rc={rc}"))
    }
}

// ---- device function table (graphics subset) --------------------------

/// Device function table (graphics subset). `destroy_device` /
/// `destroy_descriptor_pool` are resolved but never called: tearing
/// them down segfaults lavapipe (see Drop) — the `allow` records the
/// decision, not an oversight.
#[derive(Clone, Copy)]
#[allow(dead_code)]
struct GfxFns {
    create_shader_module: unsafe extern "C" fn(
        VkDevice,
        *const VkShaderModuleCreateInfo,
        *const c_void,
        *mut VkShaderModule,
    ) -> VkResult,
    destroy_shader_module: unsafe extern "C" fn(VkDevice, VkShaderModule, *const c_void) -> (),
    create_descriptor_set_layout: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkSetLayoutCreateInfo,
        *const c_void,
        *mut VkDescriptorSetLayout,
    ) -> VkResult,
    destroy_descriptor_set_layout:
        unsafe extern "C" fn(VkDevice, VkDescriptorSetLayout, *const c_void) -> (),
    create_pipeline_layout: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkPipelineLayoutCreateInfo,
        *const c_void,
        *mut VkPipelineLayout,
    ) -> VkResult,
    destroy_pipeline_layout: unsafe extern "C" fn(VkDevice, VkPipelineLayout, *const c_void) -> (),
    create_graphics_pipelines: unsafe extern "C" fn(
        VkDevice,
        VkPipeline,
        u32,
        *const VkGraphicsPipelineCreateInfo,
        *const c_void,
        *mut VkPipeline,
    ) -> VkResult,
    destroy_pipeline: unsafe extern "C" fn(VkDevice, VkPipeline, *const c_void) -> (),
    create_render_pass: unsafe extern "C" fn(
        VkDevice,
        *const VkRenderPassCreateInfo,
        *const c_void,
        *mut VkRenderPass,
    ) -> VkResult,
    destroy_render_pass: unsafe extern "C" fn(VkDevice, VkRenderPass, *const c_void) -> (),
    create_framebuffer: unsafe extern "C" fn(
        VkDevice,
        *const VkFramebufferCreateInfo,
        *const c_void,
        *mut VkFramebuffer,
    ) -> VkResult,
    destroy_framebuffer: unsafe extern "C" fn(VkDevice, VkFramebuffer, *const c_void) -> (),
    create_image: unsafe extern "C" fn(
        VkDevice,
        *const VkImageCreateInfo,
        *const c_void,
        *mut VkImage,
    ) -> VkResult,
    destroy_image: unsafe extern "C" fn(VkDevice, VkImage, *const c_void) -> (),
    get_image_memory_requirements:
        unsafe extern "C" fn(VkDevice, VkImage, *mut vkffi::VkMemoryReq) -> (),
    create_image_view: unsafe extern "C" fn(
        VkDevice,
        *const VkImageViewCreateInfo,
        *const c_void,
        *mut VkImageView,
    ) -> VkResult,
    destroy_image_view: unsafe extern "C" fn(VkDevice, VkImageView, *const c_void) -> (),
    create_sampler: unsafe extern "C" fn(
        VkDevice,
        *const VkSamplerCreateInfo,
        *const c_void,
        *mut VkSampler,
    ) -> VkResult,
    destroy_sampler: unsafe extern "C" fn(VkDevice, VkSampler, *const c_void) -> (),
    create_buffer: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkBufferCreateInfo,
        *const c_void,
        *mut VkBuffer,
    ) -> VkResult,
    get_buffer_memory_requirements:
        unsafe extern "C" fn(VkDevice, VkBuffer, *mut vkffi::VkMemoryReq) -> (),
    allocate_memory: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkMemoryAllocInfo,
        *const c_void,
        *mut VkDeviceMemory,
    ) -> VkResult,
    bind_buffer_memory: unsafe extern "C" fn(VkDevice, VkBuffer, VkDeviceMemory, u64) -> VkResult,
    bind_image_memory: unsafe extern "C" fn(VkDevice, VkImage, VkDeviceMemory, u64) -> VkResult,
    map_memory:
        unsafe extern "C" fn(VkDevice, VkDeviceMemory, u64, u64, u32, *mut *mut c_void) -> VkResult,
    unmap_memory: unsafe extern "C" fn(VkDevice, VkDeviceMemory) -> (),
    free_memory: unsafe extern "C" fn(VkDevice, VkDeviceMemory, *const c_void) -> (),
    destroy_buffer: unsafe extern "C" fn(VkDevice, VkBuffer, *const c_void) -> (),
    create_descriptor_pool: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkPoolCreateInfo,
        *const c_void,
        *mut VkDescriptorPool,
    ) -> VkResult,
    destroy_descriptor_pool: unsafe extern "C" fn(VkDevice, VkDescriptorPool, *const c_void) -> (),
    allocate_descriptor_sets: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkSetAllocInfo,
        *mut VkDescriptorSet,
    ) -> VkResult,
    update_descriptor_sets:
        unsafe extern "C" fn(VkDevice, u32, *const vkffi::VkWriteSet, u32, *const c_void) -> (),
    create_command_pool: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkCmdPoolCreateInfo,
        *const c_void,
        *mut VkCommandPool,
    ) -> VkResult,
    destroy_command_pool: unsafe extern "C" fn(VkDevice, VkCommandPool, *const c_void) -> (),
    allocate_command_buffers: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkCmdAllocInfo,
        *mut VkCommandBuffer,
    ) -> VkResult,
    begin_command_buffer:
        unsafe extern "C" fn(VkCommandBuffer, *const vkffi::VkCmdBeginInfo) -> VkResult,
    cmd_begin_render_pass:
        unsafe extern "C" fn(VkCommandBuffer, *const VkRenderPassBeginInfo, u32) -> (),
    cmd_end_render_pass: unsafe extern "C" fn(VkCommandBuffer) -> (),
    cmd_bind_pipeline: unsafe extern "C" fn(VkCommandBuffer, u32, VkPipeline) -> (),
    cmd_bind_vertex_buffers:
        unsafe extern "C" fn(VkCommandBuffer, u32, u32, *const VkBuffer, *const u64) -> (),
    cmd_bind_descriptor_sets: unsafe extern "C" fn(
        VkCommandBuffer,
        u32,
        VkPipelineLayout,
        u32,
        u32,
        *const VkDescriptorSet,
        u32,
        *const u32,
    ) -> (),
    cmd_push_constants:
        unsafe extern "C" fn(VkCommandBuffer, VkPipelineLayout, u32, u32, u32, *const c_void) -> (),
    cmd_draw: unsafe extern "C" fn(VkCommandBuffer, u32, u32, u32, u32) -> (),
    cmd_clear_attachments: unsafe extern "C" fn(
        VkCommandBuffer, u32, *const VkClearAttachment, u32, *const VkClearRect,
    ) -> (),
    get_image_subresource_layout: unsafe extern "C" fn(
        VkDevice, VkImage, *const VkImageSubresource, *mut VkSubresourceLayout,
    ) -> (),
    cmd_pipeline_barrier: unsafe extern "C" fn(
        VkCommandBuffer,
        u32,
        u32,
        u32,
        u32,
        *const c_void,
        u32,
        *const c_void,
        u32,
        *const VkImageBarrier,
    ) -> (),
    cmd_copy_image_to_buffer: unsafe extern "C" fn(
        VkCommandBuffer,
        VkImage,
        u32,
        VkBuffer,
        u32,
        *const VkBufferImageCopy,
    ) -> (),
    cmd_copy_buffer_to_image: unsafe extern "C" fn(
        VkCommandBuffer,
        VkBuffer,
        VkImage,
        u32,
        u32,
        *const VkBufferImageCopy,
    ) -> (),
    end_command_buffer: unsafe extern "C" fn(VkCommandBuffer) -> VkResult,
    reset_command_buffer: unsafe extern "C" fn(VkCommandBuffer, u32) -> VkResult,
    create_fence: unsafe extern "C" fn(
        VkDevice,
        *const vkffi::VkFenceCreateInfo,
        *const c_void,
        *mut VkFence,
    ) -> VkResult,
    destroy_fence: unsafe extern "C" fn(VkDevice, VkFence, *const c_void) -> (),
    queue_submit:
        unsafe extern "C" fn(VkQueue, u32, *const vkffi::VkSubmitInfo, VkFence) -> VkResult,
    wait_for_fences: unsafe extern "C" fn(VkDevice, u32, *const VkFence, u32, u64) -> VkResult,
    destroy_device: unsafe extern "C" fn(VkDevice, *const c_void) -> (),
}

// ---- push-constant block (fb_frag contract: cam0/cam1/cfg) -------------

/// 12 words = vec4 cam0 + vec4 cam1 + ivec4 cfg, matching
/// `fb_frag::push_constants_glsl` word for word.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct PushConstants {
    pub cam0: [f32; 4], // xyz, cos(yaw_deg)
    pub cam1: [f32; 4], // sin(yaw), shift, view_w, view_h
    pub cfg: [i32; 4],  // flags bit0 crt, bit1 corrupt; spare, spare
}

/// One `vec4` = 16 bytes; CubeRec = 3 vec4s = 12 f32s
/// (x,y,z,sx)(sy,sz,r,g)(b,tx,dam,pad).
pub const CUBE_REC_WORDS: usize = 12;
/// OvRec = 3 vec4s = 12 f32s (g=cx,cy,wfrac,hfrac)(c=r,g,b,a)(d=rot,0,0,0).

pub const OV_REC_WORDS: usize = 12;

// ---- the runner -------------------------------------------------------

/// Offscreen rasterizer for the fb0 fragment leg.
///
/// Owns a graphics device + a W×H color+depth target. `draw_blocks`
/// and `draw_overlay` compile the `fb_frag` pair for that verb once
/// (cached per (SPIR-V bytes, pipeline kind)), upload records +
/// atlas + push constants, render, and leave the pixels in the color
/// image; `readback` copies them to host RGBA8.
pub struct RasterRunner {
    od: OpenDevice,
    gf: GfxFns,
    width: u32,
    height: u32,
    color_img: VkImage,
    color_mem: VkDeviceMemory,
    color_view: VkImageView,
    depth_img: VkImage,
    depth_mem: VkDeviceMemory,
    depth_view: VkImageView,
    sampler: VkSampler,
    /// LINEAR/CLAMP sampler for HUD image records (canvas drawImage smooths).
    sampler_linear: VkSampler,
    render_pass: VkRenderPass,
    framebuffer: VkFramebuffer,
    cmd_pool: VkCommandPool,
    cmd: VkCommandBuffer,
    overlay_pipe: Option<CompiledPipe>,
    /// Pipeline compiled from a generated C2/C3 stage pair (vertex
    /// input assembly enabled), cached per SPIR-V hash.
    stage_pipe: Option<CompiledPipe>,
    /// Cached LOAD render pass + framebuffer for the overlay path
    /// (created on first overlay, destroyed in Drop — per-pass
    /// create/destroy segfaults lavapipe; see record_overlay_pass).
    load_rp: Option<VkRenderPass>,
    load_fb: Option<VkFramebuffer>,
    /// Second colour target for the GPU 180-degree flip post-pass.
    flip_img: VkImage,
    flip_mem: VkDeviceMemory,
    flip_view: VkImageView,
    flip_rp: VkRenderPass,
    flip_fb: VkFramebuffer,
    flip_pipe: Option<CompiledPipe>,
    /// Offscreen HUD layer: overlay records render here, then composite over
    /// the world colour image on the GPU.
    hud_img: VkImage,
    hud_mem: VkDeviceMemory,
    hud_view: VkImageView,
    hud_rp: VkRenderPass,
    hud_fb: VkFramebuffer,
    hud_pipe: Option<CompiledPipe>,
    hud_erase_pipe: Option<CompiledPipe>,
    _hud_clear_pipe: Option<CompiledPipe>,
    hud_comp_pipe: Option<CompiledPipe>,
    /// Deferred HUD composite: overlay records may arrive in several
    /// payloads per frame, and each `composite_hud` call must NOT blend the
    /// cumulative layer onto the world again (that double-blends earlier
    /// HUD elements). Instead mark the frame dirty and composite ONCE, at
    /// frame end/present. Stores the shader pair for that single pass.
    hud_composite_pending: bool,
    hud_comp_vert: Vec<u8>,
    hud_comp_frag: Vec<u8>,
    hud_inited: bool,
    hud_need_clear: bool,
    /// DIRECT HUD (`SH2_FB_GPU_HUD`): the runtime's GPU-HUD recorder submits
    /// the frame's complete overlay record list at frame close, so the records
    /// can be rasterized straight into the world colour image — no separate
    /// HUD layer pass and no full-screen composite pass. The world render pass
    /// is left OPEN after the blocks/stages draw so those records join it
    /// (zero extra passes). Erase (kind 3) and layer-clear (kind 4) records are
    /// consumed by the runtime's record bookkeeping; they are not rasterized
    /// here because the world is redrawn every frame, so no stale HUD pixel
    /// survives to erase.
    hud_direct: bool,
    /// A world render pass (blocks/stages) is currently open in `cmd` in
    /// direct-HUD mode. Everything that records, resets or submits the
    /// command buffer must close it first (`close_world_rp`).
    world_rp_open: bool,
    /// Overlay pipeline for records drawn INSIDE the world render pass
    /// (colour+depth attachments, kind 1 = src-alpha over the world).
    hud_direct_pipe: Option<CompiledPipe>,
    /// Current HUD image layout. draw_hud_overlay leaves it COLOR_OPTIMAL;
    /// composite_hud/upload_rgba_to_hud move it to READ_ONLY. Tracked so the
    /// next pass issues the correct transition instead of declaring a layout
    /// it is not in (undefined behaviour: stale/blocky HUD, driver faults).
    hud_layout: u32,
    /// Zero-copy present: a LINEAR host-visible BGRA image that S_px aliases.
    zerocopy: bool,
    final_img: VkImage,
    final_mem: VkDeviceMemory,
    final_view: VkImageView,
    final_rp: VkRenderPass,
    final_fb: VkFramebuffer,
    final_pipe: Option<CompiledPipe>,
    final_map: *mut u8,
    final_row_pitch: u64,
    /// Pipelines whose descriptor sets may still be referenced by commands
    /// already recorded in the open command buffer. Freed only after the
    /// frame fence is waited, never at replace time.
    retired_pipes: Vec<CompiledPipe>,
    /// Has this runner's target been drawn into since the frame began?
    /// `draw_stages_over` LOADS the existing frame (a stage split is a
    /// draw in the frame, not the start of a new one), but a stage pair
    /// that is the frame's FIRST draw has nothing to load, so it clears
    /// exactly as before. A blocks pass always clears, so it re-arms
    /// this flag for the next frame.
    frame_live: bool,
    /// Atlas images uploaded via `upload_atlas` (image + memory +
    /// view), freed in Drop. v1: the runner owns every atlas it
    /// uploads — no cross-runner sharing.
    atlases: Vec<(VkImage, VkDeviceMemory, VkImageView)>,
    /// A batched frame is recording into `cmd`: every draw appends to it,
    /// no draw ends/submits it, and `end_frame_readback` closes the whole
    /// frame with one submit. False keeps the per-draw path (each draw
    /// records + submits on its own via `submit_cmd`).
    frame_open: bool,
    /// Record buffers (records SSBO / stage VBO) recorded into the open
    /// frame. A command buffer still references them, so the batched path
    /// holds them here and frees them after the frame's submit instead of
    /// at draw time.
    frame_bufs: Vec<(VkBuffer, VkDeviceMemory)>,
    /// Fence for a submitted-but-not-yet-collected frame. Nonzero means the
    /// GPU is still running; wait_pending_frame must complete it before the
    /// readback lands or frame resources are reused.
    pending_fence: VkFence,
    /// Cached readback staging buffer (w*h*4) for the batched path: one
    /// allocation per runner, not one per frame.
    frame_stage: Option<(VkBuffer, VkDeviceMemory)>,
    /// Byte size `frame_stage` was created for. Every accessor is checked
    /// against it. `S_px` in the runtime aliases this mapping when the GPU
    /// surface is active, so handing out a too-small staging region for a
    /// larger frame would be a device-memory overwrite, not a rendering
    /// error; the guard makes that impossible even if a runner is ever
    /// resized.
    frame_stage_bytes: u64,
    /// Persistent host mapping of `frame_stage`; mapped once and reused.
    frame_stage_map: *mut u8,
    /// The fb0-oriented BGRX surface the CPU sees as `S_px`
    /// (`staging_surface()`), separate from `frame_stage` (the raw GPU
    /// read-back target). A submit-only frame copies the colour image into
    /// `frame_stage` in GPU orientation and may leave it pending for a while;
    /// `S_px` must never alias that raw image, or a CPU overlay drawn on it
    /// (or a later upload present) inherits the 180-degree world rotation.
    present_stage: Option<(VkBuffer, VkDeviceMemory)>,
    present_stage_bytes: u64,
    present_stage_map: *mut u8,
    /// Frame sequence and the sequence whose pixels `present_stage` holds.
    /// An upload present whose source is `present_stage` is only authoritative
    /// when the two match; otherwise it is a stale surface (the WSI direct
    /// present consumed the frame without a read-back) and the last raw GPU
    /// frame in `frame_stage` is presented through the flip instead.
    frame_seq: u64,
    present_seq: u64,
    /// `frame_stage` holds a completed raw colour-image copy from the last
    /// submit (valid upload source), and the frame sequence it belongs to.
    raw_stage_valid: bool,
    raw_stage_seq: u64,
    /// The open/last frame's image is already in fb0 orientation and BGRX
    /// channel order (hardware oracle vertex shader emits fb0 axes).
    frame_final_bgrx: bool,
    /// ONE record SSBO (buffer, memory, capacity), grown on demand and
    /// persistently mapped, replacing a vkCreateBuffer + vkAllocateMemory +
    /// vkBindBufferMemory + vkMapMemory + vkUnmapMemory + vkDestroyBuffer +
    /// vkFreeMemory round trip on EVERY frame. That round trip measured ~5ms
    /// of the 10.5ms 720p device path -- more than the rasterizing it fed --
    /// and it is pure allocator work: the payload is 10KB that lands in the
    /// same place every frame.
    blocks_buf: Option<(VkBuffer, VkDeviceMemory, u64)>,
    /// Persistent mapping of `blocks_buf`'s memory (HOST_VISIBLE|
    /// HOST_COHERENT, so no flush is needed after the write).
    blocks_map: *mut c_void,
    /// Tris record SSBO (28 i64 per tri = 224 bytes per tri), reused.
    tris_buf: Option<(VkBuffer, VkDeviceMemory, u64)>,
    tris_map: *mut c_void,
    /// Texstore SSBO (uint32 words), reused.
    tex_buf: Option<(VkBuffer, VkDeviceMemory, u64)>,
    tex_map: *mut c_void,
    tex_words: u32,
    tris_pipe: Option<CompiledPipe>,
    tris_pipe_wide: Option<CompiledPipe>,
    hw_pipe: Option<CompiledPipe>,
    hw_pipe_wide: Option<CompiledPipe>,
    /// Real per-frame telemetry: submissions and readbacks performed since
    /// the last `begin_frame`. One batched frame reads submits=1,
    /// readbacks=1 whatever the number of passes inside it.
    pub frame_submits: u64,
    pub frame_readbacks: u64,
    /// Optional WSI swapchain present state (opt-in via SH2_FB_WSI=1).
    wsi: Option<WsiSwapchain>,
    /// When true, color_img contains fb0-oriented BGRX (uploaded via
    /// upload_bgrx_to_color) and the WSI present must NOT 180-flip it.
    wsi_src_fb0: bool,
}

/// Everything the driver COMPILES per pipeline (modules + layouts +
/// pipeline + pool + set). Per-frame work stays buffers + descriptor
/// writes + re-record + submit (same split as the compute runner).
struct CompiledPipe {
    hash: u64,
    vert: VkShaderModule,
    frag: VkShaderModule,
    set_layout: VkDescriptorSetLayout,
    pipe_layout: VkPipelineLayout,
    pipeline: VkPipeline,
    pool: VkDescriptorPool,
    set: VkDescriptorSet,
}

// ---- WSI swapchain (opt-in, SH2_FB_WSI=1) -----------------------------
// NOTE(vkffi blocker): vkffi::open_queue_device() currently creates the VkInstance
// without VK_KHR_surface / VK_KHR_xlib_surface and the VkDevice without
// VK_KHR_swapchain, and it does not expose the VkPhysicalDevice handle.
// This WSI path resolves extension procs dynamically and fails cleanly with a
// diagnostic when required extensions/support are missing. Once vkffi adds
// extension/open support (instance: VK_KHR_surface+VK_KHR_xlib_surface, device:
// VK_KHR_swapchain, and exposes physical device / present-capable queue),
// this path can be wired to succeed with minimal change.

type VkSurfaceKHR = u64;
type VkSwapchainKHR = u64;
type VkSemaphore = u64;

#[repr(C)]
#[derive(Clone, Copy)]
struct VkSurfaceCapabilitiesKHR {
    min_image_count: u32,
    max_image_count: u32,
    current_extent: VkExtent2D,
    min_image_extent: VkExtent2D,
    max_image_extent: VkExtent2D,
    max_image_array_layers: u32,
    supported_transforms: u32,
    current_transform: u32,
    supported_composite_alpha: u32,
    supported_usage_flags: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct VkSurfaceFormatKHR {
    format: u32,
    color_space: u32,
}

#[repr(C)]
struct VkSwapchainCreateInfoKHR {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    surface: VkSurfaceKHR,
    min_image_count: u32,
    image_format: u32,
    image_color_space: u32,
    image_extent: VkExtent2D,
    image_array_layers: u32,
    image_usage: u32,
    image_sharing_mode: u32,
    queue_family_index_count: u32,
    p_queue_family_indices: *const u32,
    pre_transform: u32,
    composite_alpha: u32,
    present_mode: u32,
    clipped: u32,
    old_swapchain: VkSwapchainKHR,
}

#[repr(C)]
struct VkPresentInfoKHR {
    s_type: u32,
    p_next: *const c_void,
    wait_semaphore_count: u32,
    p_wait_semaphores: *const u64,
    swapchain_count: u32,
    p_swapchains: *const VkSwapchainKHR,
    p_image_indices: *const u32,
    p_results: *mut VkResult,
}

#[repr(C)]
struct VkXlibSurfaceCreateInfoKHR {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    dpy: *mut c_void,
    window: u64,
}

struct WsiSwapchain {
    display: *mut c_void,
    window: u64,
    surface: VkSurfaceKHR,
    swapchain: VkSwapchainKHR,
    _format: u32,
    extent: VkExtent2D,
    _images: Vec<VkImage>,
    views: Vec<VkImageView>,
    render_pass: VkRenderPass,
    framebuffers: Vec<VkFramebuffer>,
    present_pipe: Option<CompiledPipe>,
    /// Present pipeline for fb0-oriented sources (no 180 flip). Used when
    /// CPU-composited S_px is uploaded via upload_bgrx_to_color().
    present_pipe_noflip: Option<CompiledPipe>,
    // ---- present-side double buffering + semaphore handoff --------------
    // The present pass gets its OWN two command buffers, rotated every
    // present, instead of reusing the frame machinery's `self.cmd`. The
    // buffer a new present records into is therefore never the one the
    // previous present submit is executing, so no CPU fence wait is needed
    // before resetting it: only that slot's own fence (two presents old,
    // normally already signalled) is collected.
    present_cmds: [VkCommandBuffer; 2],
    /// Fence of the submit made on `present_cmds[i]`, 0 when none is pending.
    present_fences: [VkFence; 2],
    /// Acquire semaphores: signalled by vkAcquireNextImageKHR, waited by the
    /// frame/present submit (COLOR_ATTACHMENT_OUTPUT stage).
    acq_sems: [VkSemaphore; 2],
    /// Render-done semaphores: signalled by the submit, waited by
    /// vkQueuePresentKHR.
    render_sems: [VkSemaphore; 2],
    /// Slot used by the last present (flipped at the start of the next one).
    slot: usize,
    // resolved extension fns
    destroy_surface: unsafe extern "C" fn(vkffi::VkInstance, VkSurfaceKHR, *const c_void),
    destroy_swapchain: unsafe extern "C" fn(VkDevice, VkSwapchainKHR, *const c_void),
    acquire_next_image: unsafe extern "C" fn(VkDevice, VkSwapchainKHR, u64, u64, VkFence, *mut u32) -> VkResult,
    queue_present: unsafe extern "C" fn(VkQueue, *const VkPresentInfoKHR) -> VkResult,
}

impl RasterRunner {

    // ---- frame batch (one recording, one submit, one readback) -------

    /// Open a batched frame: begin ONE command buffer that every later draw
    /// appends into, and reset the per-frame counters. `end_frame_readback`
    /// closes it with a single submit + fence wait.
    ///
    /// Before this, a two-pass frame was three round trips (blocks submit,
    /// overlay submit, readback submit), each with its own transient command
    /// buffer and fence — at 720p that per-frame sync dominated.
    pub fn begin_frame(&mut self) -> Result<(), String> {
        self.close_world_rp();
        self.hud_need_clear = true;
        self.hud_composite_pending = false;
        if self.frame_open {
            self.cancel_frame();
        }
        if self.pending_fence != 0 {
            let _ = self.wait_pending_fence();
            self.free_frame_bufs();
        }
        while let Some(p) = self.retired_pipes.pop() {
            self.destroy_pipe(p);
        }
        let f = self.gf;
        vk_ok("frame-reset", unsafe {
            (f.reset_command_buffer)(self.cmd, 0)
        })?;
        let bi = vkffi::VkCmdBeginInfo {
            s_type: 42,
            p_next: ptr::null(),
            flags: CMD_ONE_TIME,
            p_inheritance_info: ptr::null(),
        };
        vk_ok("frame-begin", unsafe {
            (f.begin_command_buffer)(self.cmd, &bi)
        })?;
        self.frame_submits = 0;
        self.frame_readbacks = 0;
        self.frame_live = false;
        self.frame_final_bgrx = false;
        self.frame_seq = self.frame_seq.wrapping_add(1);
        self.frame_open = true;
        Ok(())
    }

    /// Ensure the cached readback staging buffer (w*h*4) exists and is at
    /// least `nbytes`.
    ///
    /// The size check is NOT cosmetic. This is the GPU→CPU read-back target
    /// (raw colour-image order), reused for every frame and also a transfer
    /// SOURCE for the stale-source upload fallback. Reusing a cached buffer
    /// from a smaller frame for a larger one would write past the end of the
    /// allocation. A runner's geometry is fixed, so a mismatch means a stale
    /// cache; refuse loudly instead of corrupting memory.
    fn ensure_frame_stage(&mut self, nbytes: u64) -> Result<(VkBuffer, VkDeviceMemory), String> {
        if let Some(p) = self.frame_stage {
            if self.frame_stage_bytes >= nbytes {
                return Ok(p);
            }
            return Err(format!(
                "staging buffer is {} bytes but the frame needs {nbytes} (stale readback cache)",
                self.frame_stage_bytes
            ));
        }
        let p = self.make_readback_buffer(nbytes)?;
        self.frame_stage = Some(p);
        self.frame_stage_bytes = nbytes;
        Ok(p)
    }

    /// Map the cached raw read-back buffer once and keep the mapping for the
    /// rest of the runner's life (per-frame readback).
    fn map_frame_stage(&mut self, nbytes: u64) -> Result<*mut u8, String> {
        if !self.frame_stage_map.is_null() && self.frame_stage_bytes >= nbytes {
            return Ok(self.frame_stage_map);
        }
        let (_, mem) = self.ensure_frame_stage(nbytes)?;
        let f = self.gf;
        let dev = self.dev();
        let mut p: *mut c_void = ptr::null_mut();
        vk_ok("map-readback", unsafe {
            (f.map_memory)(dev, mem, 0, nbytes, 0, &mut p)
        })?;
        self.frame_stage_map = p as *mut u8;
        Ok(self.frame_stage_map)
    }

    /// Ensure the cached fb0 present staging buffer (w*h*4) exists.
    fn ensure_present_stage(&mut self, nbytes: u64) -> Result<(VkBuffer, VkDeviceMemory), String> {
        if let Some(p) = self.present_stage {
            if self.present_stage_bytes >= nbytes {
                return Ok(p);
            }
            return Err(format!(
                "present staging buffer is {} bytes but the frame needs {nbytes} (stale cache)",
                self.present_stage_bytes
            ));
        }
        let p = self.make_present_buffer(nbytes)?;
        self.present_stage = Some(p);
        self.present_stage_bytes = nbytes;
        Ok(p)
    }

    /// Map the cached fb0 present staging buffer once and keep the mapping.
    fn map_present_stage(&mut self, nbytes: u64) -> Result<*mut u8, String> {
        if !self.present_stage_map.is_null() && self.present_stage_bytes >= nbytes {
            return Ok(self.present_stage_map);
        }
        let (_, mem) = self.ensure_present_stage(nbytes)?;
        let f = self.gf;
        let dev = self.dev();
        let mut p: *mut c_void = ptr::null_mut();
        vk_ok("map-present", unsafe {
            (f.map_memory)(dev, mem, 0, nbytes, 0, &mut p)
        })?;
        self.present_stage_map = p as *mut u8;
        Ok(self.present_stage_map)
    }

    /// Persistent BGRX staging surface for a zero-copy C framebuffer alias.
    pub fn staging_surface(&mut self) -> Result<(*mut u8, u32, u32), String> {
        if self.zerocopy {
            /* the presented surface IS the GPU's final image mapping */
            return Ok((self.final_map, self.width, self.height));
        }
        let nbytes = (self.width as u64) * (self.height as u64) * 4;
        // S_px is the CPU-visible fb0 surface, never the raw read-back
        // target: a pending submit-only frame may leave `frame_stage` in GPU
        // orientation until it is collected.
        let p = self.map_present_stage(nbytes)?;
        Ok((p, self.width, self.height))
    }

    /// Is a batched frame currently open (records can still be appended)?
    pub fn frame_is_open(&self) -> bool { self.frame_open }

    pub fn last_frame_raw_final(&self) -> bool {
        self.frame_final_bgrx
    }

    /// Upload CPU-composited BGRX pixels into the offscreen color image so
    /// the WSI present path can display them (correct HUD path).
    ///
    /// A normal source (`S_px` after a collect, or any caller buffer) is
    /// fb0-oriented (row 0 = top), so the WSI present pass must NOT 180-flip
    /// it. One exception is handled here: when the source is the CPU-visible
    /// present surface but no collect wrote it this frame, it is stale (a
    /// WSI direct present consumed the frame without a read-back). The last
    /// raw GPU frame is uploaded instead and the present pass is told to
    /// 180-flip it, so neither path can rotate the screen.
    pub fn upload_bgrx_to_color(&mut self, src: &[u8]) -> Result<(), String> {
        self.close_world_rp();
        let nbytes = (self.width as u64) * (self.height as u64) * 4;
        if src.len() != nbytes as usize {
            return Err(format!("upload_bgrx_to_color: bad size {} expected {}", src.len(), nbytes));
        }
        let present_map = self.map_present_stage(nbytes)?;
        // Orientation invariant: `present_stage` (S_px) is fb0-oriented. The
        // runtime may hand it back here even when NO collect wrote it for this
        // frame — the WSI direct present consumed the frame from the colour
        // image and discarded the pending read-back, leaving S_px stale. In
        // that case upload the last raw GPU frame instead and let the present
        // pass apply the 180-degree flip; uploading the stale S_px as "fb0"
        // would rotate the whole screen (the regular upside-down frame).
        let src_is_present = src.as_ptr() == present_map;
        let raw_path = src_is_present
            && self.present_seq != self.frame_seq
            && self.raw_stage_valid
            && self.raw_stage_seq == self.frame_seq;
        let buf = if raw_path {
            let (rbuf, _rmem) = self.ensure_frame_stage(nbytes)?;
            rbuf
        } else {
            let (pbuf, _pmem) = self.ensure_present_stage(nbytes)?;
            unsafe {
                // `src` is ALLOWED to be this very mapping: in the WSI path
                // the runtime aliases S_px to staging_surface(), so the
                // CPU-composited BGRX frame is already sitting in the
                // destination. Copying it onto itself is redundant, and
                // `copy_nonoverlapping` declares overlapping ranges undefined
                // behaviour — a debug build aborts on that precondition (the
                // 4K WSI SIGABRT). Use `copy` (memmove) only when the ranges
                // actually differ.
                if src.as_ptr() != present_map {
                    std::ptr::copy(src.as_ptr(), present_map, nbytes as usize);
                }
            }
            self.present_seq = self.frame_seq;
            pbuf
        };
        let f = self.gf;
        let cmd = self.cmd;
        // begin command buffer if needed
        let mut opened = false;
        if !self.frame_open {
            // A just-submitted frame may still be executing `self.cmd`: the
            // upload path runs right after end_frame_submit_only() left its
            // fence pending. Resetting and re-recording the buffer under an
            // in-flight submit is a use-while-in-flight (the present path
            // avoided it with its own double-buffered command buffers, the
            // upload recording does not, so it collects the fence here).
            if self.pending_fence != 0 { self.wait_pending_fence()?; }
            vk_ok("upload-bgrx-reset", unsafe { (f.reset_command_buffer)(cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo { s_type: 42, p_next: ptr::null(), flags: CMD_ONE_TIME, p_inheritance_info: ptr::null() };
            vk_ok("upload-bgrx-begin", unsafe { (f.begin_command_buffer)(cmd, &bi) })?;
            self.frame_open = true;
            opened = true;
        }
        let range = VkImageSubRange { aspect_mask: ASPECT_COLOR, base_mip_level: 0, level_count: 1, base_array_layer: 0, layer_count: 1 };
        let to_dst = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
            src_access_mask: 0, dst_access_mask: ACCESS_TRANSFER_WRITE,
            old_layout: LAYOUT_UNDEFINED, new_layout: LAYOUT_TRANSFER_DST,
            src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
            image: self.color_img, subresource_range: range,
        };
        unsafe { (f.cmd_pipeline_barrier)(cmd, STAGE_TOP, STAGE_TRANSFER, 0, 0, ptr::null(), 0, ptr::null(), 1, &to_dst); }
        let region = VkBufferImageCopy {
            buffer_offset: 0, buffer_row_length: 0, buffer_image_height: 0,
            image_subresource: VkImageSubLayers { aspect_mask: ASPECT_COLOR, mip_level: 0, base_array_layer: 0, layer_count: 1 },
            image_offset: VkOffset3D { x: 0, y: 0, z: 0 },
            image_extent: VkExtent3D { width: self.width, height: self.height, depth: 1 },
        };
        unsafe { (f.cmd_copy_buffer_to_image)(cmd, buf, self.color_img, LAYOUT_TRANSFER_DST, 1, &region); }
        let to_color = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
            src_access_mask: ACCESS_TRANSFER_WRITE, dst_access_mask: ACCESS_COLOR_WRITE | ACCESS_SHADER_READ,
            old_layout: LAYOUT_TRANSFER_DST, new_layout: LAYOUT_COLOR_OPTIMAL,
            src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
            image: self.color_img, subresource_range: range,
        };
        unsafe { (f.cmd_pipeline_barrier)(cmd, STAGE_TRANSFER, STAGE_COLOR_OUTPUT | STAGE_FRAG_SHADER, 0, 0, ptr::null(), 0, ptr::null(), 1, &to_color); }
        if opened {
            // leave open? present_wsi expects to record into cmd; but we can just submit this
            vk_ok("upload-bgrx-end", unsafe { (f.end_command_buffer)(cmd) })?;
            self.frame_open = false;
            self.submit_cmd()?;
            self.free_frame_bufs();
        }
        // `present_stage` is fb0-oriented. The fallback source is the last
        // read-back in `frame_stage`, whose orientation is exactly what the
        // flip-pass switch (frame_final_bgrx) recorded: false = raw GPU
        // image (the present pass must 180-flip), true = already fb0 (it
        // must not). Never double-mirror.
        self.wsi_src_fb0 = if raw_path { self.frame_final_bgrx } else { true };
        Ok(())
    }

    /// Upload RGBA/BGRA CPU overlay pixels into the HUD image, then transition
    /// it to SHADER_READ_ONLY for composite_hud(). No 180-flip (fb0 orientation).
    pub fn upload_rgba_to_hud(&mut self, src: &[u8]) -> Result<(), String> {
        self.close_world_rp();
        let nbytes = (self.width as u64) * (self.height as u64) * 4;
        if src.len() != nbytes as usize {
            return Err(format!("upload_rgba_to_hud: bad size {} expected {}", src.len(), nbytes));
        }
        let (buf, _mem) = self.ensure_frame_stage(nbytes)?;
        unsafe {
            let dst = self.map_frame_stage(nbytes)?;
            // Same aliasing rule as upload_bgrx_to_color: the source may be
            // the staging mapping itself (S_px), so never declare it
            // non-overlapping.
            if src.as_ptr() != dst {
                std::ptr::copy(src.as_ptr(), dst, nbytes as usize);
            }
            // This buffer was the raw colour-image read-back target; it now
            // holds HUD pixels, so it is no longer a valid world source for
            // the stale-source upload fallback.
            self.raw_stage_valid = false;
        }
        let f = self.gf;
        let cmd = self.cmd;
        let mut opened = false;
        if !self.frame_open {
            vk_ok("upload-hud-reset", unsafe { (f.reset_command_buffer)(cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo { s_type: 42, p_next: ptr::null(), flags: CMD_ONE_TIME, p_inheritance_info: ptr::null() };
            vk_ok("upload-hud-begin", unsafe { (f.begin_command_buffer)(cmd, &bi) })?;
            self.frame_open = true;
            opened = true;
        }
        let range = VkImageSubRange { aspect_mask: ASPECT_COLOR, base_mip_level: 0, level_count: 1, base_array_layer: 0, layer_count: 1 };
        let to_dst = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
            src_access_mask: 0, dst_access_mask: ACCESS_TRANSFER_WRITE,
            old_layout: self.hud_layout, new_layout: LAYOUT_TRANSFER_DST,
            src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
            image: self.hud_img, subresource_range: range,
        };
        unsafe { (f.cmd_pipeline_barrier)(cmd, STAGE_TOP, STAGE_TRANSFER, 0, 0, ptr::null(), 0, ptr::null(), 1, &to_dst); }
        let region = VkBufferImageCopy {
            buffer_offset: 0, buffer_row_length: 0, buffer_image_height: 0,
            image_subresource: VkImageSubLayers { aspect_mask: ASPECT_COLOR, mip_level: 0, base_array_layer: 0, layer_count: 1 },
            image_offset: VkOffset3D { x: 0, y: 0, z: 0 },
            image_extent: VkExtent3D { width: self.width, height: self.height, depth: 1 },
        };
        unsafe { (f.cmd_copy_buffer_to_image)(cmd, buf, self.hud_img, LAYOUT_TRANSFER_DST, 1, &region); }
        let to_read = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
            src_access_mask: ACCESS_TRANSFER_WRITE, dst_access_mask: ACCESS_SHADER_READ,
            old_layout: LAYOUT_TRANSFER_DST, new_layout: LAYOUT_READ_ONLY,
            src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
            image: self.hud_img, subresource_range: range,
        };
        unsafe { (f.cmd_pipeline_barrier)(cmd, STAGE_TRANSFER, STAGE_FRAG_SHADER, 0, 0, ptr::null(), 0, ptr::null(), 1, &to_read); }
        self.hud_inited = true;
        self.hud_layout = LAYOUT_READ_ONLY;
        if opened {
            vk_ok("upload-hud-end", unsafe { (f.end_command_buffer)(cmd) })?;
            self.frame_open = false;
            self.submit_cmd()?;
            self.free_frame_bufs();
        }
        Ok(())
    }

    /// Record the final present pass: mirror the colour image into the
    /// host-visible linear BGRA target. No copy to a staging buffer.
    fn record_finalize_pass(&mut self) -> Result<(), String> {
        self.close_world_rp();
        if !self.zerocopy { return Ok(()); }
        let f = self.gf;
        let cmd = self.cmd;
        if self.final_pipe.is_none() {
            let pipe = self.compile_pipe_rp(FINALIZE_VERT, FINALIZE_FRAG, 2, false, self.final_rp)?;
            let info = VkDescriptorImageInfo {
                sampler: self.sampler,
                image_view: self.color_view,
                image_layout: LAYOUT_READ_ONLY,
            };
            let wr = vkffi::VkWriteSet {
                s_type: 35, p_next: ptr::null(),
                dst_set: pipe.set, dst_binding: 1, dst_array_element: 0,
                descriptor_count: 1, descriptor_type: DESC_COMBINED_SAMPLER,
                p_image_info: &info as *const VkDescriptorImageInfo as *const c_void,
                p_buffer_info: ptr::null(), p_texel_view: ptr::null(),
            };
            unsafe { (f.update_descriptor_sets)(self.dev(), 1, &wr, 0, ptr::null()) };
            self.final_pipe = Some(pipe);
        }
        let range = VkImageSubRange {
            aspect_mask: ASPECT_COLOR, base_mip_level: 0, level_count: 1,
            base_array_layer: 0, layer_count: 1,
        };
        let to_read = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
            src_access_mask: ACCESS_COLOR_WRITE, dst_access_mask: ACCESS_SHADER_READ,
            old_layout: LAYOUT_COLOR_OPTIMAL, new_layout: LAYOUT_READ_ONLY,
            src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
            image: self.color_img, subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(cmd, STAGE_COLOR_OUTPUT, STAGE_FRAG_SHADER, 0, 0,
                ptr::null(), 0, ptr::null(), 1, &to_read);
        }
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(),
            render_pass: self.final_rp, framebuffer: self.final_fb,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D { width: self.width, height: self.height },
            },
            clear_value_count: 0, p_clear_values: ptr::null(),
        };
        unsafe { (f.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
        {
            let pipe = self.final_pipe.as_ref().ok_or("finalize pipe missing")?;
            let (handle, layout, set) = (pipe.pipeline, pipe.pipe_layout, pipe.set);
            unsafe {
                (f.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, handle);
                (f.cmd_bind_descriptor_sets)(cmd, BIND_GRAPHICS, layout, 0, 1, &set, 0, ptr::null());
                (f.cmd_draw)(cmd, 3, 1, 0, 0);
            }
        }
        unsafe { (f.cmd_end_render_pass)(cmd) };
        let back = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
            src_access_mask: ACCESS_SHADER_READ, dst_access_mask: ACCESS_COLOR_WRITE,
            old_layout: LAYOUT_READ_ONLY, new_layout: LAYOUT_COLOR_OPTIMAL,
            src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
            image: self.color_img, subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(cmd, STAGE_FRAG_SHADER, STAGE_COLOR_OUTPUT, 0, 0,
                ptr::null(), 0, ptr::null(), 1, &back);
        }
        Ok(())
    }

    /// Record the frame's readback, end its command buffer and submit it.
    /// Returns the staging buffer (mem, nbytes). If `wait` is true, the fence
    /// is waited here (blocking, backward-compatible); if false, the fence is
    /// left pending so the caller can overlap CPU work before collecting.
    fn end_frame_submit(&mut self, wait: bool) -> Result<(VkDeviceMemory, u64), String> {
        // A direct-HUD world pass is still open: close it so it is part of
        // this frame's submit (the HUD records are already inside it).
        self.close_world_rp();
        let f = self.gf;
        // The HUD layer is composited into the world ONCE, here, after every
        // overlay payload of the frame has been recorded into it.
        self.flush_hud_composite()?;
        let nbytes = (self.width as u64) * (self.height as u64) * 4;
        let direct_readback = !(std::env::var("SH2_FB_FLIP_PASS").map(|v| v == "1").unwrap_or(false));
        let (_buf, mem) = if self.zerocopy {
            /* the present target is host-visible: one mirrored GPU pass and
             * the mapping already holds the final BGRX surface */
            self.record_finalize_pass()?;
            (0, nbytes)
        } else {
            let (buf, mem) = self.ensure_frame_stage(nbytes)?;
            /* Copy the colour image DIRECTLY: the GPU flip pass only mirrors
             * the target, and the CPU BGRX conversion below has the mirrored
             * path too (rgba_to_bgrx_mirrored). One full-image render pass
             * less at 4K, byte-identical output. */
            if direct_readback {
                self.record_readback_copy_img(self.cmd, self.color_img, buf);
            } else {
                self.record_flip_pass()?;
                self.record_readback_copy_img(self.cmd, self.flip_img, buf);
            }
            (buf, mem)
        };
        vk_ok("frame-end", unsafe {
            (f.end_command_buffer)(self.cmd)
        })?;
        self.frame_open = false;
        if wait {
            self.submit_cmd()?;
            self.free_frame_bufs();
        } else {
            self.submit_cmd_async()?;
        }
        self.frame_final_bgrx = !direct_readback;
        if !self.zerocopy {
            self.raw_stage_valid = true;
            self.raw_stage_seq = self.frame_seq;
        }
        self.frame_readbacks += 1;
        Ok((mem, nbytes))
    }

    /// Wait for a previously submitted async frame and release its record
    /// buffers. Safe to call when no fence is pending.
    fn collect_pending_frame(&mut self) -> Result<(), String> {
        self.wait_pending_fence()?;
        self.free_frame_bufs();
        Ok(())
    }

    /// Close the open frame with exactly one submit, one fence wait and one
    /// readback. Returns RGBA8 (same orientation as `readback`); the caller
    /// owns the pixels. With no frame open this is a plain `readback`.
    pub fn end_frame_readback(&mut self) -> Result<Vec<u8>, String> {
        if !self.frame_open {
            return self.readback();
        }
        let (_mem, nbytes) = self.end_frame_submit(true)?;
        let p = self.map_frame_stage(nbytes)?;
        let n = nbytes as usize;
        let mut out = vec![0u8; n];
        if self.frame_final_bgrx {
            // The readback API historically returns the rotated target; keep
            // that raw orientation for callers of this compatibility helper.
            let w = self.width as usize;
            let h = self.height as usize;
            unsafe {
                let src = std::slice::from_raw_parts(p as *const u32, w * h);
                let dst = out.as_mut_ptr() as *mut u32;
                for y in 0..h {
                    for x in 0..w {
                        *dst.add(y * w + x) = src[(h - 1 - y) * w + (w - 1 - x)];
                    }
                }
            }
        } else {
            unsafe { std::ptr::copy_nonoverlapping(p as *const u8, out.as_mut_ptr(), n) }
        }
        Ok(out)
    }

    /// Submit the open frame but do not wait for the GPU. The caller must
    /// later call `end_frame_collect_bgrx` before reading pixels or starting
    /// a new frame. This is the overlap point: CPU work between submit and
    /// collect runs while the GPU executes.
    pub fn end_frame_submit_only(&mut self) -> Result<(), String> {
        if !self.frame_open {
            return Ok(());
        }
        self.end_frame_submit(false)?;
        Ok(())
    }

    /// Wait for a submitted frame without copying anything (zero-copy
    /// present: the pixels are already in the mapped surface).
    pub fn end_frame_wait(&mut self) -> Result<(), String> {
        self.collect_pending_frame()
    }

    /// Collect a previously submitted frame into `out` as BGRX in fb0's
    /// orientation. Waits for the pending fence, then maps/copies/converts.
    pub fn end_frame_collect_bgrx(&mut self, out: &mut [u8]) -> Result<(), String> {
        let need = (self.width as usize) * (self.height as usize) * 4;
        if out.len() < need {
            return Err(format!(
                "end_frame_collect_bgrx: out {} < {need}",
                out.len()
            ));
        }
        if self.zerocopy {
            /* pixels are already in S_px (the mapped present image) */
            self.collect_pending_frame()?;
            return Ok(());
        }
        let prof = std::env::var("FB_PROF").is_ok();
        let tp = std::time::Instant::now();
        self.collect_pending_frame()?;
        let t_wait = tp.elapsed();
        let nbytes = (self.width as u64) * (self.height as u64) * 4;
        let p = self.map_frame_stage(nbytes)?;
        let t_map = tp.elapsed();
        let n = nbytes as usize;
        let w = self.width as usize;
        let h = self.height as usize;
        let noswap = bgrx_noswap();
        unsafe {
            let src = std::slice::from_raw_parts(p as *const u8, n);
            if self.frame_final_bgrx {
                if noswap && out.as_ptr() == p as *const u8 {
                    // The staging buffer IS S_px and is already final BGRX.
                } else if noswap {
                    std::ptr::copy_nonoverlapping(src.as_ptr(), out.as_mut_ptr(), n);
                } else if out.as_ptr() == p as *const u8 {
                    for i in (0..n).step_by(4) {
                        let r = out[i];
                        out[i] = out[i + 2];
                        out[i + 2] = r;
                        out[i + 3] = 255;
                    }
                } else {
                    Self::raw_to_bgrx(src, out, w, h);
                }
            } else if out.as_ptr() == p as *const u8 {
                let tmp = src.to_vec();
                Self::rgba_to_bgrx_mirrored(&tmp, out, w, h);
            } else {
                Self::rgba_to_bgrx_mirrored(src, out, w, h);
            }
        }
        if out.as_ptr() == self.present_stage_map {
            self.present_seq = self.frame_seq;
        }
        if prof {
            let t_cv = tp.elapsed();
            let line = format!(
                "gpuprof wait={:.2}ms map={:.2}ms convert={:.2}ms total={:.2}ms\n",
                t_wait.as_secs_f64() * 1e3,
                (t_map - t_wait).as_secs_f64() * 1e3,
                (t_cv - t_map).as_secs_f64() * 1e3,
                t_cv.as_secs_f64() * 1e3
            );
            if let Ok(path) = std::env::var("FB_PROF_FILE") {
                if let Ok(mut f) = std::fs::OpenOptions::new()
                    .create(true).append(true).open(path)
                {
                    use std::io::Write;
                    let _ = f.write_all(line.as_bytes());
                }
            } else {
                eprint!("{}", line);
            }
        }
        Ok(())
    }

    /// Close the open frame and write its pixels straight out as BGRX in
    /// fb0's orientation (both axes mirrored): one submit, one readback, and
    /// ONE conversion pass from the mapped staging buffer into `out` — no
    /// intermediate RGBA buffer, no second full-frame copy.
    pub fn end_frame_bgrx(&mut self, out: &mut [u8]) -> Result<(), String> {
        let need = (self.width as usize) * (self.height as usize) * 4;
        if out.len() < need {
            return Err(format!(
                "end_frame_bgrx: out {} < {need}",
                out.len()
            ));
        }
        if !self.frame_open && self.pending_fence == 0 {
            let rgba = self.readback()?;
            let w = self.width as usize;
            let h = self.height as usize;
            if self.frame_final_bgrx {
                Self::raw_to_bgrx(&rgba, out, w, h);
            } else {
                Self::rgba_to_bgrx_mirrored(&rgba, out, w, h);
            }
            return Ok(());
        }
        let prof = std::env::var("FB_PROF").is_ok();
        let tp = std::time::Instant::now();
        let mut t_sub = 0.0f64;
        if self.frame_open {
            self.end_frame_submit_only()?;
            t_sub = tp.elapsed().as_secs_f64() * 1e3;
        }
        self.end_frame_collect_bgrx(out)?;
        if prof {
            let t_total = tp.elapsed().as_secs_f64() * 1e3;
            eprintln!(
                "prof submit={:.2}ms collect={:.2}ms total={:.2}ms",
                t_sub,
                (t_total - t_sub),
                t_total
            );
        }
        Ok(())
    }

    /// Mirror both axes and swap channels: RGBA8 (top-down, as Vulkan gives
    /// it) → BGRX in fb0's orientation. One pass, 4 bytes at a time.
    /// Colour attachment format: `SH2_FB_GPU_BGRX` renders into a
    /// B8G8R8A8 image, whose memory order is already B,G,R,X, so the
    /// read-back needs no per-pixel channel swap (2.07 M pixels/frame).
    fn color_format(&self) -> u32 {
        /* B8G8R8A8 IS THE DEFAULT: the surface word fbdev hands the window
         * is already B,G,R,X, so rendering into that order makes the
         * read-back a row copy instead of 2.07 M channel swaps. Measured at
         * 1920x1080 (median of 3, interleaved): 539/518 presented with it
         * against 517/516 without. `SH2_FB_GPU_BGRX=0` restores RGBA8. */
        if std::env::var("SH2_FB_GPU_BGRX").map(|v| v == "0").unwrap_or(false) {
            FORMAT_RGBA8
        } else {
            FORMAT_BGRA8
        }
    }

}
/// Push layout for the hardware oracle-VS path (32 B):
/// [camX,camY,camZ,yawDeg, shift,flags,vw,vh]. Yaw degrees are
/// recovered with atan2(sin,cos) so the in-shader int-milli /
/// radian chain reproduces the oracle JS value.
fn build_hw_push(push: &PushConstants) -> [f32; 8] {
    let cos_yaw = push.cam0[3];
    let sin_yaw = push.cam1[0];
    let yaw_deg = sin_yaw.atan2(cos_yaw) * (180.0 / core::f32::consts::PI);
    [push.cam0[0], push.cam0[1], push.cam0[2], yaw_deg,
     push.cam1[1], push.cfg[0] as f32, push.cam1[2], push.cam1[3]]
}

impl RasterRunner {
    pub fn rgba_to_bgrx_mirrored(rgba: &[u8], out: &mut [u8], w: usize, h: usize) {
        let need = w * h * 4;
        assert!(rgba.len() >= need && out.len() >= need);
        unsafe { copy_bgrx_mirrored(rgba.as_ptr(), out.as_mut_ptr(), w, h) }
    }

    /// Copy an already fb0-oriented readback: no axis mirroring, only the
    /// optional RGBA -> BGRX channel swap when the attachment is RGBA8.
    pub fn raw_to_bgrx(src: &[u8], out: &mut [u8], w: usize, h: usize) {
        let need = w * h * 4;
        assert!(src.len() >= need && out.len() >= need);
        if bgrx_noswap() {
            unsafe { std::ptr::copy_nonoverlapping(src.as_ptr(), out.as_mut_ptr(), need) };
        } else {
            for (s, d) in src.chunks_exact(4).zip(out.chunks_exact_mut(4)) {
                d[0] = s[2];
                d[1] = s[1];
                d[2] = s[0];
                d[3] = 255;
            }
        }
    }

    /// Abandon the open frame: nothing is submitted, its record buffers are
    /// freed and the counters go back to zero, so the caller can replay the
    /// frame on the CPU.
    pub fn cancel_frame(&mut self) {
        self.close_world_rp();
        if self.pending_fence != 0 {
            let _ = self.wait_pending_fence();
        }
        if self.frame_open {
            let f = self.gf;
            // Recording was begun but never ended; resetting discards it
            // without submitting anything.
            unsafe { (f.reset_command_buffer)(self.cmd, 0) };
            self.frame_open = false;
        }
        self.free_frame_bufs();
        self.frame_submits = 0;
        self.frame_readbacks = 0;
        self.frame_live = false;
        self.hud_composite_pending = false;
    }

    /// Recorded operations for the last frame: submits + readbacks. A batched
    /// frame reports 2 (one submit, one readback) for any number of passes.
    pub fn frame_op_count(&self) -> u32 {
        (self.frame_submits + self.frame_readbacks) as u32
    }

    pub fn reuse_readback_staging(&mut self) {
        // readback() reuses frame_stage when present; nothing to do.
    }

    pub fn upload_texstore(&mut self, words: u32, data: &[u32]) -> Result<(), String> {
        let bytes = (words as usize) * 4;
        if bytes == 0 { return Ok(()); }
        if let Some((_buf, _mem, cap)) = self.tex_buf {
            if cap < bytes as u64 {
                if let Some((ob, om, _)) = self.tex_buf.take() {
                    self.release_record_buffer(ob, om);
                }
                self.tex_map = ptr::null_mut();
            }
        }
        if self.tex_buf.is_none() {
            let cap = (bytes as u64).next_power_of_two().max(4096);
            let (buf, mem) = self.make_ssbo(cap)?;
            let f = self.gf; let dev = self.dev();
            let mut p: *mut c_void = ptr::null_mut();
            vk_ok("map-tex", unsafe { (f.map_memory)(dev, mem, 0, cap, 0, &mut p) })?;
            self.tex_buf = Some((buf, mem, cap));
            self.tex_map = p;
        }
        if !self.tex_map.is_null() && bytes > 0 {
            unsafe { std::ptr::copy_nonoverlapping(data.as_ptr() as *const u8, self.tex_map as *mut u8, bytes) };
        }
        self.tex_words = words;
        Ok(())
    }

    /// Conservative whole-block frustum test (parity-safe). Returns true only
    /// when the block AABB is provably outside the view: fully behind the
    /// near plane, or fully outside left/right/bottom/top clip planes.
    /// Behind-camera corners are treated as "may be inside" for side-plane
    /// tests so straddling blocks are never wrongly culled.
    #[inline]
    fn block_culled_by_frustum(
        ox: f64, oy: f64, oz: f64, sx: f64, sy: f64, sz: f64,
        cam_x: f64, cam_y: f64, cam_z: f64,
        cos_yaw: f64, sin_yaw: f64, shift: f64,
        proj_x: f64, proj_y: f64,
    ) -> bool {
        const W_NEAR: f64 = 0.0001;
        let hx = sx * 0.5;
        let hy = sy * 0.5;
        let hz = sz * 0.5;
        const CORNERS: [(f64, f64, f64); 8] = [
            (-1.0, -1.0, -1.0), (1.0, -1.0, -1.0),
            (-1.0,  1.0, -1.0), (1.0,  1.0, -1.0),
            (-1.0, -1.0,  1.0), (1.0, -1.0,  1.0),
            (-1.0,  1.0,  1.0), (1.0,  1.0,  1.0),
        ];
        let mut all_behind = true;
        let mut all_left = true;
        let mut all_right = true;
        let mut all_bottom = true;
        let mut all_top = true;
        for (sx_s, sy_s, sz_s) in CORNERS {
            let wx = ox + sx_s * hx;
            let wy = oy + sy_s * hy;
            let wz = oz + sz_s * hz;
            let dx = wx - cam_x;
            let dy = wy - (cam_y + 0.5);
            let dz = wz - cam_z;
            let vx = dx * cos_yaw + dz * sin_yaw;
            let vy = dy;
            let vw_ = dx * sin_yaw - dz * cos_yaw;
            if vw_ >= W_NEAR {
                all_behind = false;
                let wc = vw_;
                let cxv = vx * proj_x + shift * wc;
                let cyv = vy * proj_y;
                if cxv + wc >= 0.0 { all_left = false; }
                if wc - cxv >= 0.0 { all_right = false; }
                if cyv + wc >= 0.0 { all_bottom = false; }
                if wc - cyv >= 0.0 { all_top = false; }
            } else {
                all_left = false;
                all_right = false;
                all_bottom = false;
                all_top = false;
            }
        }
        all_behind || all_left || all_right || all_bottom || all_top
    }

    /// Build tris records (28*i64 each) from fb_blocks cube records.
    /// This mirrors fbdev.c draw_cube: cull, sort far-to-near, near-plane clip,
    /// guard-band clip, fan-triangulate, perspective-correct UV/iw.
    /// Records are in payload order. Wide-box triangles have dam|0x10000 (no depth write).
    pub fn build_tris_from_blocks(
        records: &[f32], cam_x: f64, cam_y: f64, cam_z: f64,
        cos_yaw: f64, sin_yaw: f64, shift: f64, vw: i32, vh: i32,
    ) -> Vec<i64> {
        const W_NEAR: f64 = 0.0001; // JS oracle clamps g_w >= 0.0001
        let proj_x = FB_PROG_PROJ_XNUM as f64 / FB_PROG_PROJ_XDEN as f64;
        let proj_y = FB_PROG_PROJ_YNUM as f64 / FB_PROG_PROJ_YDEN as f64;
        let proj_z = FB_PROG_PROJ_Z_DIV as f64;
        let wide_x = crate::devices::fb_wide_x_milli().unwrap_or(1100) as f64;
        let mut out_norm: Vec<i64> = Vec::new();
        let sw = vw as f64; let shh = vh as f64;
        let _gx0 = -1.0f64; let _gy0 = -1.0f64; let _gx1 = sw + 1.0; let _gy1 = shh + 1.0;
        let nrec = records.len()/12;
        let prof = std::env::var("FB_PROF").is_ok();
        let no_cull = std::env::var_os("SH2_FB_NO_CULL").is_some();
        let t0 = if prof { Some(std::time::Instant::now()) } else { None };
        let mut culled_blocks: u32 = 0;
        for ri in 0..nrec {
            let o = ri*12;
            let (ox,oy,oz) = (records[o] as f64, records[o+1] as f64, records[o+2] as f64);
            let (sx,sy,sz) = (records[o+3] as f64, records[o+4] as f64, records[o+5] as f64);
            let (tr,tg,tb) = (records[o+6] as f64, records[o+7] as f64, records[o+8] as f64);
            let tex = records[o+9] as i32;
            let damage = records[o+10] as i32;
            let mask = records[o+11] as i32;
            let wide_box = sx > wide_x;
            let _thin_box = !wide_box && sy < FB_PROG_THIN_Y as f64;
            let wide_uv = wide_box;
            // JS oracle tint space: milli units (ublk = int(uBlockColor*1000)).
            // Tris shader slot now carries milli tint; shader computes
            // vc = shade_milli*tint_milli/1000 then fr = vc*127/1000.
            // Use f32 multiply like the oracle uniform path: f32(0.7)*1000
            // rounds to 700.0 in f32, while f64-of-f32-trunc gives 699.
            let ur = (((tr as f32) * 1000.0f32) as i64).clamp(0,1000);
            let ug = (((tg as f32) * 1000.0f32) as i64).clamp(0,1000);
            let ub = (((tb as f32) * 1000.0f32) as i64).clamp(0,1000);
            let zwrite_flag: i64 = if wide_box { 0x10000 } else { 0 };
            // Conservative whole-block frustum rejection (parity-safe).
            // Skip only when the whole AABB is provably outside the view.
            // Faces of passing blocks remain in original order (no cull mask).
            if !no_cull && Self::block_culled_by_frustum(
                ox, oy, oz, sx, sy, sz,
                cam_x, cam_y, cam_z, cos_yaw, sin_yaw, shift,
                proj_x, proj_y,
            ) {
                culled_blocks += 1;
                continue;
            }
            // JS oracle order: plain index order, every face, no cull
            // mask, no thin-box skip. Clip in CLIP SPACE exactly like
            // the oracle's hardware: per-vertex w clamp (0.0001), clip
            // coords (x*PROJ_X+shift*wc, y*PROJ_Y, wc^3/PROJ_Z, wc) so
            // that z_ndc = wc^2/PROJ_Z, Sutherland vs the 6 WebGL clip planes,
            // attributes lerped in clip space, then project. Depth in
            // the fragment stage is the screen-linear interp of z_ndc
            // (what hardware computes), LEQUAL — this is what lets the
            // camera-cell grass side face (rows 644-653) win over the
            // same cube's top face, whose clip-crossing verts carry
            // z_ndc of their clamped w.
            let _ = mask;
            for bi in 0..12 {
                let fi = bi;
                // build 3 clip-space verts with attributes
                let mut cx=[0.0f64;10]; let mut cy=[0.0f64;10]; let mut cz=[0.0f64;10]; let mut cw=[0.0f64;10];
                let mut cs=[0.0f64;10]; let mut cu=[0.0f64;10]; let mut cv=[0.0f64;10];
                for k in 0..3 {
                    let vi = CUBE_I[fi*3+k];
                    let s0s = CUBE_SHADE[vi];
                    let (uu0,vv0) = if wide_uv {
                        // JS wide UV (mimecroft-vertex.glsl:124-127):
                        //   vu_u = (ap_x*usc_x)/1000 + uop_x
                        //   vu_v = (ap_z*usc_z)/1000 + uop_z
                        // with int milli trunc division. ap is +-500/0,
                        // usc/uop are milli ints of the f32 payload.
                        // The old f64 path (ap*sx/1e6+ox) differs by the
                        // truncation residue, which shifts texels on
                        // the wide floor/ceiling planes (right-edge
                        // stone band). Reproduce the int path exactly:
                        // milli(t) = int(f32(t)*1000) trunc.
                        // NOTE payload scales are already milli
                        // (SX=20000 for a 20-wide box: old wx formula
                        // ap*sx/1e6+ox gives +-10), positions are world.
                        // So usc_milli = sx as i64, uop_milli = ox*1000.
                        let apx = CUBE_P[vi*3] as i64;
                        let apz = CUBE_P[vi*3+2] as i64;
                        let uscx = sx as i64;
                        let uscz = sz as i64;
                        let uopx = ((ox as f32) * 1000.0f32) as i64;
                        let uopz = ((oz as f32) * 1000.0f32) as i64;
                        (((apx*uscx)/1000 + uopx) as f64 / 1000.0,
                         ((apz*uscz)/1000 + uopz) as f64 / 1000.0)
                    } else {
                        (CUBE_UV[vi*2], CUBE_UV[vi*2+1])
                    };
                    let wx = CUBE_P[vi*3]*sx/1000000.0+ox;
                    let wy = CUBE_P[vi*3+1]*sy/1000000.0+oy;
                    let wz = CUBE_P[vi*3+2]*sz/1000000.0+oz;
                    let dx=wx-cam_x; let dy=wy-(cam_y+0.5); let dz=wz-cam_z;
                    let vx = dx*cos_yaw + dz*sin_yaw;
                    let vy = dy;
                    let vw_ = dx*sin_yaw - dz*cos_yaw;
                    let wc = if vw_ < W_NEAR { W_NEAR } else { vw_ };
                    cx[k] = vx*proj_x + shift*wc;
                    cy[k] = vy*proj_y;
                    cz[k] = wc*wc/proj_z;
                    cw[k] = wc;
                    cs[k] = s0s; cu[k] = uu0; cv[k] = vv0;
                }
                // Sutherland vs 6 planes: cx+cw>=0, cw-cx>=0, cy+cw>=0,
                // cw-cy>=0, cz+cw>=0, cw-cz>=0 (WebGL clip volume).
                let mut np: usize = 3;
                for plane in 0..6 {
                    let dist = |e: usize, cx:&[f64;10], cy:&[f64;10], cz:&[f64;10], cw:&[f64;10]| -> f64 {
                        match plane {
                            0 => cx[e] + cw[e],
                            1 => cw[e] - cx[e],
                            2 => cy[e] + cw[e],
                            3 => cw[e] - cy[e],
                            4 => cz[e] + cw[e],
                            _ => cw[e] - cz[e],
                        }
                    };
                    let mut qx=[0.0f64;10]; let mut qy=[0.0f64;10]; let mut qz=[0.0f64;10]; let mut qw=[0.0f64;10];
                    let mut qs=[0.0f64;10]; let mut qu=[0.0f64;10]; let mut qv=[0.0f64;10];
                    let mut m: usize = 0;
                    for e in 0..np {
                        let e2 = (e+1)%np;
                        let d0 = dist(e,&cx,&cy,&cz,&cw);
                        let d1 = dist(e2,&cx,&cy,&cz,&cw);
                        if d0 >= 0.0 && m < 10 {
                            qx[m]=cx[e]; qy[m]=cy[e]; qz[m]=cz[e]; qw[m]=cw[e]; qs[m]=cs[e]; qu[m]=cu[e]; qv[m]=cv[e]; m+=1;
                        }
                        if (d0>=0.0) != (d1>=0.0) && m < 10 {
                            let t = d0/(d0-d1);
                            qx[m]=cx[e]+(cx[e2]-cx[e])*t; qy[m]=cy[e]+(cy[e2]-cy[e])*t;
                            qz[m]=cz[e]+(cz[e2]-cz[e])*t; qw[m]=cw[e]+(cw[e2]-cw[e])*t;
                            qs[m]=cs[e]+(cs[e2]-cs[e])*t; qu[m]=cu[e]+(cu[e2]-cu[e])*t; qv[m]=cv[e]+(cv[e2]-cv[e])*t;
                            m+=1;
                        }
                    }
                    np = m;
                    cx=qx; cy=qy; cz=qz; cw=qw; cs=qs; cu=qu; cv=qv;
                    if np < 3 { break; }
                }
                if np < 3 { continue; }
                // project clipped verts to screen; iw = 1/w for the
                // fragment stage's perspective-correct UV interp.
                let mut px=[0.0f64;10]; let mut py=[0.0f64;10]; let mut psh=[0.0f64;10];
                let mut pu=[0.0f64;10]; let mut pv=[0.0f64;10]; let mut piw=[0.0f64;10]; let mut pz=[0.0f64;10];
                for e in 0..np {
                    let iw = 1.0/cw[e];
                    px[e] = (cx[e]*iw*0.5+0.5)*sw;
                    py[e] = (0.5-cy[e]*iw*0.5)*shh;
                    psh[e] = cs[e]; pu[e] = cu[e]; pv[e] = cv[e]; piw[e] = iw;
                    pz[e] = cz[e]*iw; // z_ndc with cz lerped in clip space (hardware)
                }
                // fan triangulate -> tris records
                for k in 2..np {
                    let idxs = [0usize, k-1, k];
                    let mut vx=[0i64;3]; let mut vyv=[0i64;3]; let mut vs=[0i64;3]; let mut vu=[0i64;3]; let mut vv_=[0i64;3]; let mut vw_=[0i64;3]; let mut vz=[0i64;3];
                    let mut minx=f64::INFINITY; let mut miny=f64::INFINITY; let mut maxx=f64::NEG_INFINITY; let mut maxy=f64::NEG_INFINITY;
                    for j in 0..3 {
                        let ii=idxs[j];
                        let x=px[ii]; let y=py[ii];
                        if x<minx{minx=x;} if x>maxx{maxx=x;} if y<miny{miny=y;} if y>maxy{maxy=y;}
                        vx[j]=(x*65536.0).round() as i64;
                        vyv[j]=(y*65536.0).round() as i64;
                        vs[j]=(psh[ii]).round() as i64; // shade already in 0..1000
                        vu[j]=(pu[ii]*65536.0).round() as i64;
                        vv_[j]=(pv[ii]*65536.0).round() as i64;
                        vw_[j]=(piw[ii]*6553600000000.0).round() as i64; // iw * 1e8 at 65536 scale (high precision for depth ties)
                        vz[j]=(pz[ii]*1099511627776.0).round() as i64; // z_ndc * 2^40 (clip-lerped cz/cw)
                    }
                    let area = (vx[1]-vx[0])*(vyv[2]-vyv[0]) - (vyv[1]-vyv[0])*(vx[2]-vx[0]);
                    if area == 0 { continue; }
                    // normalize winding to positive area (CPU does this)
                    let (i1,i2,area2) = if area < 0 { (2usize,1usize,-area) } else { (1usize,2usize,area) };
                    let _qminx = (minx * 65536.0).floor() as i64;
                    let _qminy = (miny * 65536.0).floor() as i64;
                    let _qmaxx = (maxx * 65536.0).ceil() as i64;
                    let _qmaxy = (maxy * 65536.0).ceil() as i64;
                    // v: x,y,s,u,v,w for v0,v1,v2, area, zndc0,zndc1,zndc2, quadmaxy(0), ur,ug,ub, tex, dam
                    // (quad bounds computed in the vertex shader from verts;
                    // slots 19-21 carry per-vertex z_ndc so the fragment
                    // stage reproduces hardware screen-linear depth over
                    // the clip-space polygon, cz lerped — the camera-cell
                    // strip case (rows 644-653) hinges on crossing verts
                    // keeping ~front-vert z_ndc, not wc/64.)
                    out_norm.extend_from_slice(&[
                        vx[0],vyv[0],vs[0],vu[0],vv_[0],vw_[0],
                        vx[i1],vyv[i1],vs[i1],vu[i1],vv_[i1],vw_[i1],
                        vx[i2],vyv[i2],vs[i2],vu[i2],vv_[i2],vw_[i2],
                        area2, vz[0], vz[i1], vz[i2], 0,
                        ur, ug, ub, tex as i64, (damage as i64) | zwrite_flag,
                    ]);
                }
            }
        }
        if let Some(t0) = t0 {
            let dt = t0.elapsed().as_secs_f64() * 1e3;
            let tris = out_norm.len() / 28;
            eprintln!(
                "fbprof-build_tris blocks={} culled={} kept={} tris={} time={:.2}ms",
                nrec,
                culled_blocks,
                (nrec as u32).saturating_sub(culled_blocks),
                tris,
                dt,
            );
        }
        out_norm
    }

    pub fn draw_tris_pass(&mut self, tris_bytes: &[u8], w: u32, h: u32, flags: u32, vw: u32, vh: u32, crack: i32, clear: bool, vert_spv: &[u8], frag_spv: &[u8], atlas_view: VkImageView) -> Result<(), String> {
        self.close_world_rp();
        if tris_bytes.is_empty() { return Err("tris: empty payload".to_string()); }
        self.frame_final_bgrx = false;
        let n_tris = (tris_bytes.len() / (28 * 8)) as u32;
        let bytes_used = tris_bytes.len();
        if n_tris == 0 { return Err("tris: no complete records".to_string()); }
        let hash = Self::spv_hash(vert_spv).wrapping_mul(31).wrapping_add(Self::spv_hash(frag_spv));
        let replace = match &self.tris_pipe { Some(p) => p.hash != hash, None => true };
        if replace {
            // kind 0: depth test+write (CPU S_zb). The shader writes gl_FragDepth.
            let pipe = self.compile_pipe(vert_spv, frag_spv, 0, false)?;
            if let Some(old) = self.tris_pipe.take() { self.destroy_pipe(old); }
            self.tris_pipe = Some(pipe);
        }
        // depth-clamp feature is enabled at device open for this pipeline;
        // writing gl_FragDepth forces late depth in Vulkan either way.
        if let Some((_buf, _mem, cap)) = self.tris_buf {
            if cap < bytes_used as u64 {
                if let Some((ob, om, _)) = self.tris_buf.take() { self.release_record_buffer(ob, om); }
                self.tris_map = ptr::null_mut();
            }
        }
        if self.tris_buf.is_none() {
            let cap = (bytes_used as u64).next_power_of_two().max(64*1024);
            let (buf, mem) = self.make_ssbo(cap)?;
            let f = self.gf; let dev = self.dev();
            let mut p: *mut c_void = ptr::null_mut();
            vk_ok("map-tris", unsafe { (f.map_memory)(dev, mem, 0, cap, 0, &mut p) })?;
            self.tris_buf = Some((buf, mem, cap));
            self.tris_map = p;
        }
        let (tris_ssbo, _tris_mem, tris_cap) = self.tris_buf.unwrap();
        if !self.tris_map.is_null() {
            unsafe { std::ptr::copy_nonoverlapping(tris_bytes.as_ptr(), self.tris_map as *mut u8, bytes_used) };
        }
        if self.tex_buf.is_none() {
            let (buf, mem) = self.make_ssbo(16)?;
            let f = self.gf; let dev = self.dev();
            let mut p: *mut c_void = ptr::null_mut();
            vk_ok("map-tex-empty", unsafe { (f.map_memory)(dev, mem, 0, 16, 0, &mut p) })?;
            unsafe { std::ptr::write_bytes(p as *mut u8, 0, 16) };
            self.tex_buf = Some((buf, mem, 16));
            self.tex_map = p;
            self.tex_words = 0;
        }
        let (tex_ssbo, _tex_mem, tex_cap) = self.tex_buf.unwrap();
        let tex_bytes = (self.tex_words as usize) * 4;
        let tex_range = if tex_bytes > 0 { tex_bytes as u64 } else { tex_cap.max(16) };
        let (pipe_pipeline, pipe_layout, pipe_set) = {
            let p = self.tris_pipe.as_ref().ok_or("tris pipe missing")?;
            (p.pipeline, p.pipe_layout, p.set)
        };
        {
            let f = self.gf; let dev = self.dev();
            let buf_info0 = vkffi::VkDescriptorBufferInfo { buffer: tris_ssbo, offset: 0, range: tris_cap };
            let img_info = VkDescriptorImageInfo { sampler: self.sampler, image_view: atlas_view, image_layout: LAYOUT_READ_ONLY };
            let buf_info2 = vkffi::VkDescriptorBufferInfo { buffer: tex_ssbo, offset: 0, range: tex_range };
            let writes = [
                vkffi::VkWriteSet { s_type: 35, p_next: ptr::null(), dst_set: pipe_set, dst_binding: 0, dst_array_element: 0, descriptor_count: 1, descriptor_type: DESC_STORAGE_BUFFER, p_image_info: ptr::null(), p_buffer_info: &buf_info0 as *const vkffi::VkDescriptorBufferInfo, p_texel_view: ptr::null() },
                vkffi::VkWriteSet { s_type: 35, p_next: ptr::null(), dst_set: pipe_set, dst_binding: 1, dst_array_element: 0, descriptor_count: 1, descriptor_type: DESC_COMBINED_SAMPLER, p_image_info: &img_info as *const VkDescriptorImageInfo as *const c_void, p_buffer_info: ptr::null(), p_texel_view: ptr::null() },
                vkffi::VkWriteSet { s_type: 35, p_next: ptr::null(), dst_set: pipe_set, dst_binding: 2, dst_array_element: 0, descriptor_count: 1, descriptor_type: DESC_STORAGE_BUFFER, p_image_info: ptr::null(), p_buffer_info: &buf_info2 as *const vkffi::VkDescriptorBufferInfo, p_texel_view: ptr::null() },
            ];
            unsafe { (f.update_descriptor_sets)(dev, writes.len() as u32, writes.as_ptr(), 0, ptr::null()) };
        }

        // Payload-order draw: per-record in stream order. Wide records
        // (dam bit 0x10000) test but do not write depth. ORACLE: the JS
        // draws the bg floor/ceiling planes FIRST with gl.depthMask(0)
        // (MIMEcroft.sh:2204/2304) — verified. (Making wide tris write
        // depth was tried: 104190 diffs, blocks lost to the backdrop.)
        let mut has_wide = false;
        for i in 0..n_tris {
            let off = i as usize * 28 * 8 + 27 * 8;
            let dam = i64::from_le_bytes(tris_bytes[off..off+8].try_into().unwrap());
            if dam & 0x10000 != 0 { has_wide = true; break; }
        }
        if has_wide {
            if self.tris_pipe_wide.is_none() {
                let wp = self.compile_pipe(vert_spv, frag_spv, 3, false)?;
                self.tris_pipe_wide = Some(wp);
            }
            let ws = self.tris_pipe_wide.as_ref().unwrap().set;
            let f2 = self.gf; let dev2 = self.dev();
            let b0 = vkffi::VkDescriptorBufferInfo { buffer: tris_ssbo, offset: 0, range: tris_cap };
            let im9 = VkDescriptorImageInfo { sampler: self.sampler, image_view: atlas_view, image_layout: LAYOUT_READ_ONLY };
            let b2 = vkffi::VkDescriptorBufferInfo { buffer: tex_ssbo, offset: 0, range: tex_range };
            let ws_ = [
                vkffi::VkWriteSet { s_type: 35, p_next: ptr::null(), dst_set: ws, dst_binding: 0, dst_array_element: 0, descriptor_count: 1, descriptor_type: DESC_STORAGE_BUFFER, p_image_info: ptr::null(), p_buffer_info: &b0 as *const vkffi::VkDescriptorBufferInfo, p_texel_view: ptr::null() },
                vkffi::VkWriteSet { s_type: 35, p_next: ptr::null(), dst_set: ws, dst_binding: 1, dst_array_element: 0, descriptor_count: 1, descriptor_type: DESC_COMBINED_SAMPLER, p_image_info: &im9 as *const VkDescriptorImageInfo as *const c_void, p_buffer_info: ptr::null(), p_texel_view: ptr::null() },
                vkffi::VkWriteSet { s_type: 35, p_next: ptr::null(), dst_set: ws, dst_binding: 2, dst_array_element: 0, descriptor_count: 1, descriptor_type: DESC_STORAGE_BUFFER, p_image_info: ptr::null(), p_buffer_info: &b2 as *const vkffi::VkDescriptorBufferInfo, p_texel_view: ptr::null() },
            ];
            unsafe { (f2.update_descriptor_sets)(dev2, ws_.len() as u32, ws_.as_ptr(), 0, ptr::null()) };
        }
        let f = self.gf;
        let do_clear = clear || !self.frame_live;
        let (render_pass, framebuffer) = if do_clear {
            (self.render_pass, self.framebuffer)
        } else {
            self.ensure_load_pass()?
        };
        if !self.frame_open {
            vk_ok("reset-cmd", unsafe { (f.reset_command_buffer)(self.cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo { s_type: 42, p_next: ptr::null(), flags: CMD_ONE_TIME, p_inheritance_info: ptr::null() };
            vk_ok("begin-cmd", unsafe { (f.begin_command_buffer)(self.cmd, &bi) })?;
        }
        let clears = [VkClearValue { color: [0.0,0.0,0.0,1.0] }, VkClearValue { color: [1.0,0.0,0.0,0.0] }];
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(),
            render_pass, framebuffer,
            render_area: VkRect2D { offset: VkOffset2D{x:0,y:0}, extent: VkExtent2D{width:w,height:h} },
            clear_value_count: if do_clear { 2 } else { 0 },
            p_clear_values: if do_clear { clears.as_ptr() } else { ptr::null() },
        };
        unsafe { (f.cmd_begin_render_pass)(self.cmd, &rpbi, CONTENTS_INLINE) };
        let pc_bytes: [i32; 12] = [w as i32, h as i32, flags as i32, vw as i32, vh as i32, crack, 0, 0, 0, 0, 0, 0];
        unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, pipe_pipeline) };
        unsafe { (f.cmd_bind_descriptor_sets)(self.cmd, BIND_GRAPHICS, pipe_layout, 0, 1, &pipe_set, 0, ptr::null()) };
        unsafe { (f.cmd_push_constants)(self.cmd, pipe_layout, STAGE_VERTEX | STAGE_FRAGMENT, 0, 48, pc_bytes.as_ptr() as *const c_void) };
        unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, pipe_pipeline) };
        unsafe { (f.cmd_bind_descriptor_sets)(self.cmd, BIND_GRAPHICS, pipe_layout, 0, 1, &pipe_set, 0, ptr::null()) };
        if has_wide {
            let wp = self.tris_pipe_wide.as_ref().unwrap();
            let mut cur_wide = false;
            for i in 0..n_tris {
                let off = i as usize * 28 * 8 + 27 * 8;
                let dam = i64::from_le_bytes(tris_bytes[off..off+8].try_into().unwrap());
                let is_wide = dam & 0x10000 != 0;
                if is_wide != cur_wide {
                    if is_wide {
                        unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, wp.pipeline) };
                        unsafe { (f.cmd_bind_descriptor_sets)(self.cmd, BIND_GRAPHICS, wp.pipe_layout, 0, 1, &wp.set, 0, ptr::null()) };
                    } else {
                        unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, pipe_pipeline) };
                        unsafe { (f.cmd_bind_descriptor_sets)(self.cmd, BIND_GRAPHICS, pipe_layout, 0, 1, &pipe_set, 0, ptr::null()) };
                    }
                    cur_wide = is_wide;
                }
                let lay = if is_wide { wp.pipe_layout } else { pipe_layout };
                let mut pcx = pc_bytes; pcx[9] = i as i32;
                unsafe { (f.cmd_push_constants)(self.cmd, lay, STAGE_VERTEX | STAGE_FRAGMENT, 0, 48, pcx.as_ptr() as *const c_void) };
                unsafe { (f.cmd_draw)(self.cmd, 6, 1, 0, 0) };
            }
            unsafe { (f.cmd_end_render_pass)(self.cmd) };
        } else {
            unsafe { (f.cmd_draw)(self.cmd, 6, n_tris, 0, 0) };
            unsafe { (f.cmd_end_render_pass)(self.cmd) };
        }
        if !self.frame_open {
            vk_ok("end-cmd", unsafe { (f.end_command_buffer)(self.cmd) })?;
            self.submit_cmd()?;
        }
        self.frame_live = true;
        Ok(())
    }

    /// Free a record buffer now, or hold it until the open frame's submit.
    fn release_record_buffer(&mut self, buf: VkBuffer, mem: VkDeviceMemory) {
        if self.frame_open {
            self.frame_bufs.push((buf, mem));
        } else {
            let f = self.gf;
            let dev = self.dev();
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            unsafe { (f.free_memory)(dev, mem, ptr::null()) };
        }
    }

    fn free_frame_bufs(&mut self) {
        let f = self.gf;
        let dev = self.dev();
        for (buf, mem) in self.frame_bufs.drain(..) {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            unsafe { (f.free_memory)(dev, mem, ptr::null()) };
        }
    }

    /// Open a graphics device (lavapipe honors VK_ICD_FILENAMES via
    /// the loader) and build a `width`×`height` offscreen target.
    pub fn new(width: u32, height: u32) -> Result<Self, String> {
        let od = vkffi::open_queue_device(QUEUE_GRAPHICS_BIT, "graphics")?;
        Self::new_with_device(width, height, od)
    }

    /// Open the raster runner on an already-opened Vulkan device (used by the
    /// WSI path so the instance/device carry the surface+swapchain extensions).
    pub(crate) fn new_with_device(width: u32, height: u32, od: OpenDevice) -> Result<Self, String> {
        if width == 0 || height == 0 || width > 8192 || height > 8192 {
            return Err(format!("bad raster size {width}x{height}"));
        }
        let gf: GfxFns = {
            macro_rules! d {
                ($n:literal) => {
                    od.vk.dproc(od.inst, od.dev, $n)
                };
            }
            GfxFns {
                create_shader_module: d!("vkCreateShaderModule"),
                destroy_shader_module: d!("vkDestroyShaderModule"),
                create_descriptor_set_layout: d!("vkCreateDescriptorSetLayout"),
                destroy_descriptor_set_layout: d!("vkDestroyDescriptorSetLayout"),
                create_pipeline_layout: d!("vkCreatePipelineLayout"),
                destroy_pipeline_layout: d!("vkDestroyPipelineLayout"),
                create_graphics_pipelines: d!("vkCreateGraphicsPipelines"),
                destroy_pipeline: d!("vkDestroyPipeline"),
                create_render_pass: d!("vkCreateRenderPass"),
                destroy_render_pass: d!("vkDestroyRenderPass"),
                create_framebuffer: d!("vkCreateFramebuffer"),
                destroy_framebuffer: d!("vkDestroyFramebuffer"),
                create_image: d!("vkCreateImage"),
                destroy_image: d!("vkDestroyImage"),
                get_image_memory_requirements: d!("vkGetImageMemoryRequirements"),
                create_image_view: d!("vkCreateImageView"),
                destroy_image_view: d!("vkDestroyImageView"),
                create_sampler: d!("vkCreateSampler"),
                destroy_sampler: d!("vkDestroySampler"),
                create_buffer: d!("vkCreateBuffer"),
                get_buffer_memory_requirements: d!("vkGetBufferMemoryRequirements"),
                allocate_memory: d!("vkAllocateMemory"),
                bind_buffer_memory: d!("vkBindBufferMemory"),
                bind_image_memory: d!("vkBindImageMemory"),
                map_memory: d!("vkMapMemory"),
                unmap_memory: d!("vkUnmapMemory"),
                free_memory: d!("vkFreeMemory"),
                destroy_buffer: d!("vkDestroyBuffer"),
                create_descriptor_pool: d!("vkCreateDescriptorPool"),
                destroy_descriptor_pool: d!("vkDestroyDescriptorPool"),
                allocate_descriptor_sets: d!("vkAllocateDescriptorSets"),
                update_descriptor_sets: d!("vkUpdateDescriptorSets"),
                create_command_pool: d!("vkCreateCommandPool"),
                destroy_command_pool: d!("vkDestroyCommandPool"),
                allocate_command_buffers: d!("vkAllocateCommandBuffers"),
                begin_command_buffer: d!("vkBeginCommandBuffer"),
                cmd_begin_render_pass: d!("vkCmdBeginRenderPass"),
                cmd_end_render_pass: d!("vkCmdEndRenderPass"),
                cmd_bind_pipeline: d!("vkCmdBindPipeline"),
                cmd_bind_vertex_buffers: d!("vkCmdBindVertexBuffers"),
                cmd_bind_descriptor_sets: d!("vkCmdBindDescriptorSets"),
                cmd_push_constants: d!("vkCmdPushConstants"),
                cmd_draw: d!("vkCmdDraw"),
                cmd_clear_attachments: d!("vkCmdClearAttachments"),
                get_image_subresource_layout: d!("vkGetImageSubresourceLayout"),
                cmd_pipeline_barrier: d!("vkCmdPipelineBarrier"),
                cmd_copy_image_to_buffer: d!("vkCmdCopyImageToBuffer"),
                cmd_copy_buffer_to_image: d!("vkCmdCopyBufferToImage"),
                end_command_buffer: d!("vkEndCommandBuffer"),
                reset_command_buffer: d!("vkResetCommandBuffer"),
                create_fence: d!("vkCreateFence"),
                destroy_fence: d!("vkDestroyFence"),
                queue_submit: d!("vkQueueSubmit"),
                wait_for_fences: d!("vkWaitForFences"),
                destroy_device: d!("vkDestroyDevice"),
            }
        };
        let mut r = RasterRunner {
            od,
            gf,
            width,
            height,
            color_img: 0,
            color_mem: 0,
            color_view: 0,
            depth_img: 0,
            depth_mem: 0,
            depth_view: 0,
            sampler: 0,
            sampler_linear: 0,
            render_pass: 0,
            framebuffer: 0,
            cmd_pool: 0,
            cmd: ptr::null_mut(),
            overlay_pipe: None,
            stage_pipe: None,
            load_rp: None,
            load_fb: None,
            flip_img: 0,
            flip_mem: 0,
            flip_view: 0,
            flip_rp: 0,
            flip_fb: 0,
            flip_pipe: None,
            hud_img: 0,
            hud_mem: 0,
            hud_view: 0,
            hud_rp: 0,
            hud_fb: 0,
            hud_pipe: None,
            hud_erase_pipe: None,
            _hud_clear_pipe: None,
            hud_comp_pipe: None,
            hud_composite_pending: false,
            hud_comp_vert: Vec::new(),
            hud_comp_frag: Vec::new(),
            hud_inited: false,
            hud_need_clear: true,
            hud_direct: std::env::var("SH2_FB_GPU_HUD")
                .map(|v| !v.is_empty() && v != "0")
                .unwrap_or(false)
                && !std::env::var("SH2_FB_HUD_LAYER")
                    .map(|v| !v.is_empty() && v != "0")
                    .unwrap_or(false),
            world_rp_open: false,
            hud_direct_pipe: None,
            hud_layout: LAYOUT_UNDEFINED,
            zerocopy: false,
            final_img: 0,
            final_mem: 0,
            final_view: 0,
            final_rp: 0,
            final_fb: 0,
            final_pipe: None,
            final_map: ptr::null_mut(),
            final_row_pitch: 0,
            retired_pipes: Vec::new(),
            frame_live: false,
            atlases: Vec::new(),
            frame_open: false,
            frame_bufs: Vec::new(),
            pending_fence: 0,
            frame_stage: None,
            frame_stage_bytes: 0,
            frame_stage_map: ptr::null_mut(),
            present_stage: None,
            present_stage_bytes: 0,
            present_stage_map: ptr::null_mut(),
            frame_seq: 0,
            present_seq: 0,
            raw_stage_valid: false,
            raw_stage_seq: 0,
            frame_final_bgrx: false,
            blocks_buf: None,
            blocks_map: ptr::null_mut(),
            tris_buf: None,
            tris_map: ptr::null_mut(),
            tex_buf: None,
            tex_map: ptr::null_mut(),
            tex_words: 0,
            tris_pipe: None,
            hw_pipe: None,
            hw_pipe_wide: None,
            tris_pipe_wide: None,
            frame_submits: 0,
            frame_readbacks: 0,
            wsi: None,
            wsi_src_fb0: false,
        };
        r.build_target()?;
        Ok(r)
    }

    fn dev(&self) -> VkDevice {
        self.od.dev
    }

    /// HOST_VISIBLE + COHERENT + CACHED where the device offers it, falling
    /// back to the plain host-visible one. The CPU reads every read-back
    /// frame with a per-pixel pass (the mirror in copy_bgrx_mirrored), and
    /// from an UNCACHED mapping that pass measured ~5ms at 1920x1080 — a
    /// write-combined read per pixel, which is the slowest way to read
    /// 8.3MB there is. A cached mapping is the same bytes served by the
    /// normal cache hierarchy. Uploads keep the same preference: a cached
    /// write-back store is the good case for CPU-written instance data too.
    fn mem_type_cached(&self, bits: u32) -> Result<u32, String> {
        {
            static mut GATE: i8 = -1;
            let g = unsafe { GATE };
            let g = if g < 0 {
                let v = match std::env::var("SH2_FB_GPU_NOCACHE") {
                    Ok(v) => v != "0" && !v.is_empty(),
                    Err(_) => false,
                };
                unsafe { GATE = if v { 1 } else { 0 } };
                unsafe { GATE }
            } else {
                g
            };
            if g == 1 {
                return self.mem_type(bits);
            }
        }
        for i in 0..self.od.mem_props.type_count {
            let t = &self.od.mem_props.types[i as usize];
            if bits & (1 << i) != 0
                && t.property_flags
                    & (MEM_HOST_VISIBLE_BIT | MEM_HOST_COHERENT_BIT | MEM_HOST_CACHED_BIT)
                    == (MEM_HOST_VISIBLE_BIT | MEM_HOST_COHERENT_BIT | MEM_HOST_CACHED_BIT)
            {
                return Ok(i);
            }
        }
        self.mem_type(bits)
    }

    /// Where a colour/depth IMAGE lives. Nothing on the CPU maps these: the
    /// frame leaves through `vkCmdCopyImageToBuffer` into a host-visible
    /// buffer (`readback_bgrx`), the depth image is never read at all.
    ///
    /// v1 asked for host-visible coherent memory here anyway, which only a
    /// unified-memory device can offer for an optimal-tiling image: on the
    /// Intel iGPU and on lavapipe every memory type carries the host bits,
    /// so it never showed — but on a discrete GPU (the RTX 2070 here) the
    /// image's `memoryTypeBits` are device-local only, and the whole device
    /// open failed with "no host-visible coherent memory type" before a
    /// single triangle was drawn. Preference order:
    ///   1. device-local + host-visible (UMA, or a resizable BAR): one
    ///      allocation, no staging, still copyable to the readback buffer;
    ///   2. device-local only: the correct home for a GPU-only image, and
    ///      what a discrete card reports;
    ///   3. host-visible coherent, as before, for a device whose image
    ///      types only offer that.
    fn mem_type_image(&self, bits: u32) -> Result<u32, String> {
        let has = |want: u32| -> Option<u32> {
            for i in 0..self.od.mem_props.type_count {
                let t = &self.od.mem_props.types[i as usize];
                if bits & (1 << i) != 0 && t.property_flags & want == want {
                    return Some(i);
                }
            }
            None
        };
        if let Some(i) = has(MEM_DEVICE_LOCAL_BIT | MEM_HOST_VISIBLE_BIT) {
            return Ok(i);
        }
        if let Some(i) = has(MEM_DEVICE_LOCAL_BIT) {
            return Ok(i);
        }
        if let Ok(i) = self.mem_type_cached(bits) {
            return Ok(i);
        }
        // LAST RESORT, and correct here: `bits` is the set the driver says
        // the image may use, and nothing on the CPU ever touches this image,
        // so ANY of those types is a valid home for it. Refusing because the
        // set happens to carry no host flag is what made a discrete GPU
        // unusable (`no host-visible coherent memory type` at open). The
        // mask and the table go into the failure text so a real "no type at
        // all" reports itself instead of being guessed at.
        for i in 0..self.od.mem_props.type_count {
            if bits & (1 << i) != 0 {
                return Ok(i);
            }
        }
        let mut table = String::new();
        for i in 0..self.od.mem_props.type_count {
            let t = &self.od.mem_props.types[i as usize];
            table.push_str(&format!(" [{i}]=0x{:x}", t.property_flags));
        }
        Err(format!(
            "image memory: no memory type in mask 0x{bits:x}; types:{table}"
        ))
    }

    fn mem_type(&self, bits: u32) -> Result<u32, String> {
        for i in 0..self.od.mem_props.type_count {
            let t = &self.od.mem_props.types[i as usize];
            if bits & (1 << i) != 0
                && t.property_flags & (MEM_HOST_VISIBLE_BIT | MEM_HOST_COHERENT_BIT)
                    == (MEM_HOST_VISIBLE_BIT | MEM_HOST_COHERENT_BIT)
            {
                return Ok(i);
            }
        }
        Err("no host-visible coherent memory type".to_string())
    }

    /// Color + depth images, views, sampler, render pass, framebuffer,
    /// command pool/buffer. The IMAGES are device-local where the device
    /// offers it (see `mem_type_image`); their pixels reach the CPU through
    /// a copy into a host-visible readback buffer, not through a mapping.
    fn build_target(&mut self) -> Result<(), String> {
        let f = &self.gf;
        let dev = self.dev();
        // Color image: RGBA8, color-attach + sampled + transfer-src.
        let (color_img, color_mem) = self.make_image(
            self.color_format(),
            USAGE_COLOR_ATTACH | USAGE_SAMPLED | USAGE_TRANSFER_SRC,
            ASPECT_COLOR,
        )?;
        // Depth image: D32, depth-attach.
        let (depth_img, depth_mem) =
            self.make_image(FORMAT_D32, USAGE_DEPTH_ATTACH, ASPECT_DEPTH)?;
        self.color_img = color_img;
        self.color_mem = color_mem;
        self.depth_img = depth_img;
        self.depth_mem = depth_mem;
        self.color_view = self.make_view(color_img, self.color_format(), VIEW_TYPE_2D, ASPECT_COLOR, 1)?;
        self.depth_view = self.make_view(depth_img, FORMAT_D32, VIEW_TYPE_2D, ASPECT_DEPTH, 1)?;
        // NEAREST sampler (fb_frag: "texels are byte-exact under
        // NEAREST filtering"). u/v REPEAT, not clamp: the device's
        // frag_sample() fract()s (and wraps negatives) before picking a
        // texel, and wide floor/ceiling boxes carry world-unit UVs (one
        // repeat per world unit, `blocks_vertex`'s sc.x > FB_WIDE_X branch),
        // so clamping would smear the last texel across the whole slab.
        // REPEAT is that fract() in the sampler; at u == 1.0 it wraps to
        // texel 0, which is what fract(1.0) gives the device. The array
        // layer (w) is not wrapped.
        let sci = VkSamplerCreateInfo {
            s_type: STYPE_SAMPLER_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            mag_filter: FILTER_NEAREST,
            min_filter: FILTER_NEAREST,
            mipmap_mode: MIPMAP_NEAREST,
            address_u: ADDRESS_REPEAT,
            address_v: ADDRESS_REPEAT,
            address_w: ADDRESS_CLAMP,
            mip_lod_bias: 0.0,
            anisotropy_enable: 0,
            max_anisotropy: 1.0,
            compare_enable: 0,
            compare_op: 0,
            min_lod: 0.0,
            max_lod: 0.0,
            border_color: 0,
            unnormalized_coordinates: 0,
        };
        let mut sampler: VkSampler = 0;
        vk_ok("create-sampler", unsafe {
            (f.create_sampler)(dev, &sci, ptr::null(), &mut sampler)
        })?;
        self.sampler = sampler;
        {
            // canvas drawImage: bilinear filtering, clamp at the edges.
            let sci = VkSamplerCreateInfo {
                s_type: STYPE_SAMPLER_CREATE_INFO, p_next: ptr::null(), flags: 0,
                mag_filter: FILTER_LINEAR, min_filter: FILTER_LINEAR,
                mipmap_mode: MIPMAP_NEAREST,
                address_u: ADDRESS_CLAMP, address_v: ADDRESS_CLAMP, address_w: ADDRESS_CLAMP,
                mip_lod_bias: 0.0, anisotropy_enable: 0, max_anisotropy: 1.0,
                compare_enable: 0, compare_op: 0, min_lod: 0.0, max_lod: 0.0,
                border_color: 0, unnormalized_coordinates: 0,
            };
            let mut sl: VkSampler = 0;
            vk_ok("create-sampler-linear", unsafe {
                (f.create_sampler)(dev, &sci, ptr::null(), &mut sl)
            })?;
            self.sampler_linear = sl;
        }
        // Render pass: color (clear→present-src layout handled by
        // explicit barriers at readback) + depth (clear→dontcare).
        // `SH2_FB_GPU_NOCLEAR`: skip the 8.3 MB colour memset at 1920x1080.
        // Only sound when the payload covers every pixel; the parity gate is
        // the arbiter (uncovered pixels show stale data and are refused).
        let noclear = std::env::var("SH2_FB_GPU_NOCLEAR").map(|v| v != "0").unwrap_or(false);
        let color_att = VkAttachmentDesc {
            flags: 0,
            format: self.color_format(),
            samples: 1,
            load_op: if noclear { LOAD_DONT_CARE } else { LOAD_CLEAR },
            store_op: STORE_STORE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_UNDEFINED,
            final_layout: LAYOUT_COLOR_OPTIMAL,
        };
        // `SH2_FB_GPU_NODEPTH`: the payload is painter-sorted far-to-near, so
        // with depth test AND write enabled every fragment passes and the
        // buffer only costs an 8.3 MB clear at 1920x1080 plus a depth
        // read/write per fragment. With the test off the buffer is dead
        // weight, so its clear is dropped too (DONT_CARE load = no memset).
        // The parity gate is the arbiter: the CPU reference draws in payload
        // order, so a depth change that alters the picture is refused.
        let nodepth = std::env::var("SH2_FB_GPU_NODEPTH").map(|v| v != "0").unwrap_or(false);
        let depth_att = VkAttachmentDesc {
            flags: 0,
            format: FORMAT_D32,
            samples: 1,
            load_op: if nodepth { LOAD_DONT_CARE } else { LOAD_CLEAR },
            // Store depth: the hardware blocks path splits wide and normal
            // records across two render passes, and the second pass LOADs the
            // depth written/cleared by the first. DONT_CARE left it undefined
            // (on a discrete GPU: zeroed = near, so every normal record failed
            // the LEQUAL depth test and walls/ceiling vanished).
            store_op: STORE_STORE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_UNDEFINED,
            final_layout: LAYOUT_DEPTH_OPTIMAL,
        };
        let atts = [color_att, depth_att];
        let color_ref = VkAttachmentRef {
            attachment: 0,
            layout: LAYOUT_COLOR_OPTIMAL,
        };
        let depth_ref = VkAttachmentRef {
            attachment: 1,
            layout: LAYOUT_DEPTH_OPTIMAL,
        };
        let subpass = VkSubpassDesc {
            flags: 0,
            pipeline_bind_point: BIND_GRAPHICS,
            input_attachment_count: 0,
            p_input_attachments: ptr::null(),
            color_attachment_count: 1,
            p_color_attachments: &color_ref,
            p_resolve_attachments: ptr::null(),
            p_depth_stencil_attachment: &depth_ref,
            preserve_attachment_count: 0,
            p_preserve_attachments: ptr::null(),
        };
        let dep = VkSubpassDep {
            src_subpass: SUBPASS_EXTERNAL as u32,
            dst_subpass: 0,
            src_stage_mask: STAGE_COLOR_OUTPUT,
            dst_stage_mask: STAGE_COLOR_OUTPUT,
            src_access_mask: 0,
            dst_access_mask: ACCESS_COLOR_WRITE | ACCESS_DEPTH_WRITE,
            dependency_flags: 0,
        };
        let rpci = VkRenderPassCreateInfo {
            s_type: STYPE_RENDER_PASS_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            attachment_count: 2,
            p_attachments: atts.as_ptr(),
            subpass_count: 1,
            p_subpasses: &subpass,
            dependency_count: 1,
            p_dependencies: &dep,
        };
        let mut rp: VkRenderPass = 0;
        vk_ok("create-render-pass", unsafe {
            (f.create_render_pass)(dev, &rpci, ptr::null(), &mut rp)
        })?;
        self.render_pass = rp;
        let views = [self.color_view, self.depth_view];
        let fbci = VkFramebufferCreateInfo {
            s_type: STYPE_FRAMEBUFFER_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            render_pass: rp,
            attachment_count: 2,
            p_attachments: views.as_ptr(),
            width: self.width,
            height: self.height,
            layers: 1,
        };
        let mut fb: VkFramebuffer = 0;
        vk_ok("create-framebuffer", unsafe {
            (f.create_framebuffer)(dev, &fbci, ptr::null(), &mut fb)
        })?;
        self.framebuffer = fb;
        // Second colour target + 1-attachment render pass for the GPU
        // 180-degree flip post-pass (exact texelFetch, no CPU mirror).
        let (flip_img, flip_mem) = self.make_image(
            self.color_format(),
            USAGE_COLOR_ATTACH | USAGE_TRANSFER_SRC | USAGE_SAMPLED,
            ASPECT_COLOR,
        )?;
        self.flip_img = flip_img;
        self.flip_mem = flip_mem;
        self.flip_view = self.make_view(flip_img, self.color_format(), VIEW_TYPE_2D, ASPECT_COLOR, 1)?;
        let flip_att = VkAttachmentDesc {
            flags: 0,
            format: self.color_format(),
            samples: 1,
            load_op: LOAD_DONT_CARE,
            store_op: STORE_STORE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_UNDEFINED,
            final_layout: LAYOUT_COLOR_OPTIMAL,
        };
        let flip_ref = VkAttachmentRef {
            attachment: 0,
            layout: LAYOUT_COLOR_OPTIMAL,
        };
        let flip_sub = VkSubpassDesc {
            flags: 0,
            pipeline_bind_point: BIND_GRAPHICS,
            input_attachment_count: 0,
            p_input_attachments: ptr::null(),
            color_attachment_count: 1,
            p_color_attachments: &flip_ref,
            p_resolve_attachments: ptr::null(),
            p_depth_stencil_attachment: ptr::null(),
            preserve_attachment_count: 0,
            p_preserve_attachments: ptr::null(),
        };
        let flip_dep = VkSubpassDep {
            src_subpass: SUBPASS_EXTERNAL as u32,
            dst_subpass: 0,
            src_stage_mask: STAGE_TOP,
            dst_stage_mask: STAGE_COLOR_OUTPUT,
            src_access_mask: 0,
            dst_access_mask: ACCESS_COLOR_WRITE,
            dependency_flags: 0,
        };
        let flip_rpci = VkRenderPassCreateInfo {
            s_type: STYPE_RENDER_PASS_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            attachment_count: 1,
            p_attachments: &flip_att,
            subpass_count: 1,
            p_subpasses: &flip_sub,
            dependency_count: 1,
            p_dependencies: &flip_dep,
        };
        let mut flip_rp: VkRenderPass = 0;
        vk_ok("create-flip-pass", unsafe {
            (f.create_render_pass)(dev, &flip_rpci, ptr::null(), &mut flip_rp)
        })?;
        self.flip_rp = flip_rp;
        let flip_views = [self.flip_view];
        let flip_fbci = VkFramebufferCreateInfo {
            s_type: STYPE_FRAMEBUFFER_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            render_pass: flip_rp,
            attachment_count: 1,
            p_attachments: flip_views.as_ptr(),
            width: self.width,
            height: self.height,
            layers: 1,
        };
        let mut flip_fb: VkFramebuffer = 0;
        vk_ok("create-flip-fb", unsafe {
            (f.create_framebuffer)(dev, &flip_fbci, ptr::null(), &mut flip_fb)
        })?;
        self.flip_fb = flip_fb;
        const FLIP_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/flip.vert.spv"));
        const FLIP_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/flip.frag.spv"));
        let fp = self.compile_pipe_rp_geom(FLIP_VERT, None, FLIP_FRAG, 2, false, flip_rp)?;
        let flip_img_info = VkDescriptorImageInfo {
            sampler: self.sampler,
            image_view: self.color_view,
            image_layout: LAYOUT_READ_ONLY,
        };
        let flip_write = vkffi::VkWriteSet {
            s_type: 35,
            p_next: ptr::null(),
            dst_set: fp.set,
            dst_binding: 1,
            dst_array_element: 0,
            descriptor_count: 1,
            descriptor_type: DESC_COMBINED_SAMPLER,
            p_image_info: &flip_img_info as *const VkDescriptorImageInfo as *const c_void,
            p_buffer_info: ptr::null(),
            p_texel_view: ptr::null(),
        };
        unsafe { (f.update_descriptor_sets)(dev, 1, &flip_write, 0, ptr::null()) };
        self.flip_pipe = Some(fp);
        // ── HUD layer target ────────────────────────────────────────────
        // Overlay records render into their own colour image (so `C` and
        // `E` mean "clear/erase the HUD", never the world), then one
        // textured pass composites that image over the world on the GPU.
        let (hud_img, hud_mem) = self.make_image(
            self.color_format(),
            USAGE_COLOR_ATTACH | USAGE_SAMPLED,
            ASPECT_COLOR,
        )?;
        self.hud_img = hud_img;
        self.hud_mem = hud_mem;
        self.hud_view = self.make_view(hud_img, self.color_format(), VIEW_TYPE_2D, ASPECT_COLOR, 1)?;
        let hud_att = VkAttachmentDesc {
            flags: 0,
            format: self.color_format(),
            samples: 1,
            load_op: LOAD_LOAD,
            store_op: STORE_STORE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_COLOR_OPTIMAL,
            final_layout: LAYOUT_COLOR_OPTIMAL,
        };
        let hud_ref = VkAttachmentRef { attachment: 0, layout: LAYOUT_COLOR_OPTIMAL };
        let hud_sub = VkSubpassDesc {
            flags: 0, pipeline_bind_point: BIND_GRAPHICS,
            input_attachment_count: 0, p_input_attachments: ptr::null(),
            color_attachment_count: 1, p_color_attachments: &hud_ref,
            p_resolve_attachments: ptr::null(), p_depth_stencil_attachment: ptr::null(),
            preserve_attachment_count: 0, p_preserve_attachments: ptr::null(),
        };
        let hud_dep = VkSubpassDep {
            src_subpass: SUBPASS_EXTERNAL as u32, dst_subpass: 0,
            src_stage_mask: STAGE_COLOR_OUTPUT | STAGE_FRAG_SHADER,
            dst_stage_mask: STAGE_COLOR_OUTPUT,
            src_access_mask: ACCESS_COLOR_WRITE | ACCESS_SHADER_READ,
            dst_access_mask: ACCESS_COLOR_WRITE,
            dependency_flags: 0,
        };
        let hud_rpci = VkRenderPassCreateInfo {
            s_type: STYPE_RENDER_PASS_CREATE_INFO, p_next: ptr::null(), flags: 0,
            attachment_count: 1, p_attachments: &hud_att,
            subpass_count: 1, p_subpasses: &hud_sub,
            dependency_count: 1, p_dependencies: &hud_dep,
        };
        let mut hud_rp: VkRenderPass = 0;
        vk_ok("create-hud-pass", unsafe {
            (f.create_render_pass)(dev, &hud_rpci, ptr::null(), &mut hud_rp)
        })?;
        self.hud_rp = hud_rp;
        let hud_views = [self.hud_view];
        let hud_fbci = VkFramebufferCreateInfo {
            s_type: STYPE_FRAMEBUFFER_CREATE_INFO, p_next: ptr::null(), flags: 0,
            render_pass: hud_rp, attachment_count: 1, p_attachments: hud_views.as_ptr(),
            width: self.width, height: self.height, layers: 1,
        };
        let mut hud_fb: VkFramebuffer = 0;
        vk_ok("create-hud-fb", unsafe {
            (f.create_framebuffer)(dev, &hud_fbci, ptr::null(), &mut hud_fb)
        })?;
        self.hud_fb = hud_fb;
        // ── zero-copy present target (opt-in) ──────────────────────────
        // A LINEAR host-visible BGRA image: the GPU writes the mirrored
        // final frame into it, S_px aliases the mapping, and fbwin presents
        // it. No readback, no CPU conversion.
        if std::env::var("SH2_FB_ZEROCOPY").map(|v| v != "0").unwrap_or(false) {
            let (final_img, final_mem) = self.make_image_linear_host(
                FORMAT_BGRA8, USAGE_COLOR_ATTACH | USAGE_SAMPLED)?;
            self.final_img = final_img;
            self.final_mem = final_mem;
            self.final_view = self.make_view(final_img, FORMAT_BGRA8, VIEW_TYPE_2D, ASPECT_COLOR, 1)?;
            let mut q: *mut c_void = ptr::null_mut();
            vk_ok("map-present", unsafe {
                (f.map_memory)(dev, final_mem, 0, u64::MAX, 0, &mut q)
            })?;
            let sub = VkImageSubresource { aspect_mask: ASPECT_COLOR, mip_level: 0, array_layer: 0 };
            let mut lay = VkSubresourceLayout { offset: 0, size: 0, row_pitch: 0, array_pitch: 0, depth_pitch: 0 };
            unsafe { (f.get_image_subresource_layout)(dev, final_img, &sub, &mut lay) };
            if lay.row_pitch != (self.width as u64) * 4 {
                return Err(format!("zero-copy: row pitch {} != width*4 {}", lay.row_pitch, self.width as u64 * 4));
            }
            self.final_map = unsafe { (q as *mut u8).add(lay.offset as usize) };
            self.final_row_pitch = lay.row_pitch;
            let f_att = VkAttachmentDesc {
                flags: 0, format: FORMAT_BGRA8, samples: 1,
                load_op: LOAD_DONT_CARE, store_op: STORE_STORE,
                stencil_load_op: LOAD_DONT_CARE, stencil_store_op: STORE_DONT_CARE,
                initial_layout: LAYOUT_UNDEFINED, final_layout: LAYOUT_COLOR_OPTIMAL,
            };
            let f_ref = VkAttachmentRef { attachment: 0, layout: LAYOUT_COLOR_OPTIMAL };
            let f_sub = VkSubpassDesc {
                flags: 0, pipeline_bind_point: BIND_GRAPHICS,
                input_attachment_count: 0, p_input_attachments: ptr::null(),
                color_attachment_count: 1, p_color_attachments: &f_ref,
                p_resolve_attachments: ptr::null(), p_depth_stencil_attachment: ptr::null(),
                preserve_attachment_count: 0, p_preserve_attachments: ptr::null(),
            };
            let f_dep = VkSubpassDep {
                src_subpass: SUBPASS_EXTERNAL as u32, dst_subpass: 0,
                src_stage_mask: STAGE_TOP, dst_stage_mask: STAGE_COLOR_OUTPUT,
                src_access_mask: 0, dst_access_mask: ACCESS_COLOR_WRITE,
                dependency_flags: 0,
            };
            let rpci = VkRenderPassCreateInfo {
                s_type: STYPE_RENDER_PASS_CREATE_INFO, p_next: ptr::null(), flags: 0,
                attachment_count: 1, p_attachments: &f_att,
                subpass_count: 1, p_subpasses: &f_sub,
                dependency_count: 1, p_dependencies: &f_dep,
            };
            let mut rp: VkRenderPass = 0;
            vk_ok("create-final-pass", unsafe {
                (f.create_render_pass)(dev, &rpci, ptr::null(), &mut rp)
            })?;
            self.final_rp = rp;
            let views = [self.final_view];
            let fbci = VkFramebufferCreateInfo {
                s_type: STYPE_FRAMEBUFFER_CREATE_INFO, p_next: ptr::null(), flags: 0,
                render_pass: rp, attachment_count: 1, p_attachments: views.as_ptr(),
                width: self.width, height: self.height, layers: 1,
            };
            let mut fb: VkFramebuffer = 0;
            vk_ok("create-final-fb", unsafe {
                (f.create_framebuffer)(dev, &fbci, ptr::null(), &mut fb)
            })?;
            self.final_fb = fb;
            self.zerocopy = true;
        }
        // Command pool + buffer (graphics family).
        let cpci = vkffi::VkCmdPoolCreateInfo {
            s_type: 39,
            p_next: ptr::null(),
            flags: 0,
            queue_family_index: self.od.family,
        };
        let mut pool: VkCommandPool = 0;
        vk_ok("cmd-pool", unsafe {
            (f.create_command_pool)(dev, &cpci, ptr::null(), &mut pool)
        })?;
        self.cmd_pool = pool;
        let cai = vkffi::VkCmdAllocInfo {
            s_type: 40,
            p_next: ptr::null(),
            pool,
            level: 0,
            count: 1,
        };
        let mut cmd: VkCommandBuffer = ptr::null_mut();
        vk_ok("alloc-cmd", unsafe {
            (f.allocate_command_buffers)(dev, &cai, &mut cmd)
        })?;
        self.cmd = cmd;
        Ok(())
    }

    fn make_image(
        &self,
        format: u32,
        usage: u32,
        aspect: u32,
    ) -> Result<(VkImage, VkDeviceMemory), String> {
        let _ = aspect;
        let f = &self.gf;
        let dev = self.dev();
        let ici = VkImageCreateInfo {
            s_type: STYPE_IMAGE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            image_type: IMAGE_TYPE_2D,
            format: format,
            extent: VkExtent3D {
                width: self.width,
                height: self.height,
                depth: 1,
            },
            mip_levels: 1,
            array_layers: 1,
            samples: 1,
            tiling: TILING_OPTIMAL,
            usage,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
            initial_layout: LAYOUT_UNDEFINED,
        };
        let mut img: VkImage = 0;
        vk_ok("create-image", unsafe {
            (f.create_image)(dev, &ici, ptr::null(), &mut img)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        // VkMemoryReq fields are pub(crate) — construct via helper.
        unsafe { (f.get_image_memory_requirements)(dev, img, &mut req) };
        let ai = vkffi::VkMemoryAllocInfo::for_type(5, req.size, self.mem_type_image(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_image)(dev, img, ptr::null()) };
            return Err(format!("vulkan allocate-image-memory failed: rc={r}"));
        }
        vk_ok("bind-image-memory", unsafe {
            (f.bind_image_memory)(dev, img, mem, 0)
        })?;
        Ok((img, mem))
    }

    /// Host-visible coherent memory for an image (the zero-copy present
    /// target). Distinct from `mem_type_image`, which prefers device-local.
    fn mem_type_image_host(&self, bits: u32) -> Result<u32, String> {
        for i in 0..self.od.mem_props.type_count {
            let t = &self.od.mem_props.types[i as usize];
            if bits & (1 << i) != 0
                && t.property_flags & (MEM_HOST_VISIBLE_BIT | MEM_HOST_COHERENT_BIT)
                    == (MEM_HOST_VISIBLE_BIT | MEM_HOST_COHERENT_BIT)
            {
                return Ok(i);
            }
        }
        Err("no host-visible coherent memory type for the present image".to_string())
    }

    /// LINEAR-tiled, host-visible colour image. Its bytes are the surface a
    /// window can present, so S_px can alias it and no readback is needed.
    fn make_image_linear_host(&self, format: u32, usage: u32)
        -> Result<(VkImage, VkDeviceMemory), String>
    {
        let f = &self.gf;
        let dev = self.dev();
        let ici = VkImageCreateInfo {
            s_type: STYPE_IMAGE_CREATE_INFO, p_next: ptr::null(), flags: 0,
            image_type: IMAGE_TYPE_2D, format,
            extent: VkExtent3D { width: self.width, height: self.height, depth: 1 },
            mip_levels: 1, array_layers: 1, samples: 1,
            tiling: TILING_LINEAR, usage,
            sharing_mode: SHARING_EXCLUSIVE, queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(), initial_layout: LAYOUT_UNDEFINED,
        };
        let mut img: VkImage = 0;
        vk_ok("create-present-image", unsafe {
            (f.create_image)(dev, &ici, ptr::null(), &mut img)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        unsafe { (f.get_image_memory_requirements)(dev, img, &mut req) };
        let ai = vkffi::VkMemoryAllocInfo::for_type(
            5, req.size, self.mem_type_image_host(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_image)(dev, img, ptr::null()) };
            return Err(format!("vulkan allocate-present-image failed: rc={r}"));
        }
        vk_ok("bind-present-image", unsafe {
            (f.bind_image_memory)(dev, img, mem, 0)
        })?;
        Ok((img, mem))
    }

    fn make_view(
        &self,
        img: VkImage,
        format: u32,
        view_type: u32,
        aspect: u32,
        layers: u32,
    ) -> Result<VkImageView, String> {
        let f = &self.gf;
        let ici = VkImageViewCreateInfo {
            s_type: STYPE_IMAGE_VIEW_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            image: img,
            view_type,
            format,
            components: VkComponentMapping {
                r: SWIZZLE_IDENTITY,
                g: SWIZZLE_IDENTITY,
                b: SWIZZLE_IDENTITY,
                a: SWIZZLE_IDENTITY,
            },
            subresource_range: VkImageSubRange {
                aspect_mask: aspect,
                base_mip_level: 0,
                level_count: 1,
                base_array_layer: 0,
                layer_count: layers,
            },
        };
        let mut view: VkImageView = 0;
        vk_ok("create-image-view", unsafe {
            (f.create_image_view)(self.dev(), &ici, ptr::null(), &mut view)
        })?;
        Ok(view)
    }
}

impl RasterRunner {
    // ---- host-visible buffers -------------------------------------

    fn make_ssbo(&self, bytes: u64) -> Result<(VkBuffer, VkDeviceMemory), String> {
        self.make_buffer(bytes, BUFFER_USAGE_STORAGE)
    }

    fn make_buffer(&self, bytes: u64, usage: u32) -> Result<(VkBuffer, VkDeviceMemory), String> {
        let f = &self.gf;
        let dev = self.dev();
        let bci = vkffi::VkBufferCreateInfo {
            s_type: 12,
            p_next: ptr::null(),
            flags: 0,
            size: bytes.max(16),
            usage,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
        };
        let mut buf: VkBuffer = 0;
        vk_ok("create-ssbo", unsafe {
            (f.create_buffer)(dev, &bci, ptr::null(), &mut buf)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        unsafe { (f.get_buffer_memory_requirements)(dev, buf, &mut req) };
        let ai = vkffi::VkMemoryAllocInfo::for_type(5, req.size, self.mem_type(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            return Err(format!("vulkan allocate-ssbo failed: rc={r}"));
        }
        vk_ok("bind-ssbo", unsafe {
            (f.bind_buffer_memory)(dev, buf, mem, 0)
        })?;
        Ok((buf, mem))
    }

    fn write_bytes(&self, mem: VkDeviceMemory, bytes: &[u8]) -> Result<(), String> {
        let f = &self.gf;
        let mut p: *mut c_void = ptr::null_mut();
        vk_ok("map-ssbo", unsafe {
            (f.map_memory)(self.dev(), mem, 0, bytes.len() as u64, 0, &mut p)
        })?;
        unsafe { std::ptr::copy_nonoverlapping(bytes.as_ptr(), p as *mut u8, bytes.len()) };
        unsafe { (f.unmap_memory)(self.dev(), mem) };
        Ok(())
    }

    /// Host-visible BGRX buffer for the CPU-visible `S_px` surface. Unlike
    /// the read-back target it is also a transfer SOURCE (upload_bgrx_to_color
    /// copies it back into the colour image for the WSI upload present).
    fn make_present_buffer(&self, bytes: u64) -> Result<(VkBuffer, VkDeviceMemory), String> {
        let f = &self.gf;
        let dev = self.dev();
        let bci = vkffi::VkBufferCreateInfo {
            s_type: 12,
            p_next: ptr::null(),
            flags: 0,
            size: bytes,
            usage: BUFFER_USAGE_TRANSFER_SRC | BUFFER_USAGE_TRANSFER_DST,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
        };
        let mut buf: VkBuffer = 0;
        vk_ok("create-present", unsafe {
            (f.create_buffer)(dev, &bci, ptr::null(), &mut buf)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        unsafe { (f.get_buffer_memory_requirements)(dev, buf, &mut req) };
        let ai = vkffi::VkMemoryAllocInfo::for_type(5, req.size, self.mem_type_cached(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            return Err(format!("vulkan allocate-present failed: rc={r}"));
        }
        vk_ok("bind-present", unsafe {
            (f.bind_buffer_memory)(dev, buf, mem, 0)
        })?;
        Ok((buf, mem))
    }

    fn make_readback_buffer(&self, bytes: u64) -> Result<(VkBuffer, VkDeviceMemory), String> {
        let f = &self.gf;
        let dev = self.dev();
        let bci = vkffi::VkBufferCreateInfo {
            s_type: 12,
            p_next: ptr::null(),
            flags: 0,
            size: bytes,
            usage: BUFFER_USAGE_TRANSFER_SRC | BUFFER_USAGE_TRANSFER_DST,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
        };
        let mut buf: VkBuffer = 0;
        vk_ok("create-readback", unsafe {
            (f.create_buffer)(dev, &bci, ptr::null(), &mut buf)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        unsafe { (f.get_buffer_memory_requirements)(dev, buf, &mut req) };
        // CACHED where offered: this is the one buffer the CPU reads back
        // per pixel every frame, and the mapping is the hot side of the
        // transfer (see mem_type_cached). Unlocked where a device has no
        // cached host type — the plain host-visible one is the fallback.
        let ai = vkffi::VkMemoryAllocInfo::for_type(5, req.size, self.mem_type_cached(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            return Err(format!("vulkan allocate-readback failed: rc={r}"));
        }
        vk_ok("bind-readback", unsafe {
            (f.bind_buffer_memory)(dev, buf, mem, 0)
        })?;
        Ok((buf, mem))
    }

    // ---- atlas upload ---------------------------------------------

    /// Upload `layers` RGBA8 layers of `size`×`size` into a
    /// `sampler2DArray` image + view. Stable layer mapping: game texture slot
    /// == layer index; layer 9 is the crack texture (callers pad/match fbdev.c).
    /// Returns (image, memory, view); runner owns destruction on Drop. Use
    /// `release_atlas` before replacing to avoid leaks.
    pub fn upload_atlas(
        &mut self,
        layers_rgba: &[u8],
        nlayers: u32,
        size: u32,
    ) -> Result<(VkImage, VkDeviceMemory, VkImageView), String> {
        let f = self.gf;
        let dev = self.dev();
        let want = (nlayers as usize) * (size as usize) * (size as usize) * 4;
        if layers_rgba.len() != want {
            return Err(format!(
                "atlas bytes {} != {nlayers}x{size}x{size}x4={want}",
                layers_rgba.len()
            ));
        }
        // Device image (optimal tiling, transfer-dst + sampled).
        let ici = VkImageCreateInfo {
            s_type: STYPE_IMAGE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            image_type: IMAGE_TYPE_2D,
            format: FORMAT_RGBA8,
            extent: VkExtent3D {
                width: size,
                height: size,
                depth: 1,
            },
            mip_levels: 1,
            array_layers: nlayers,
            samples: 1,
            tiling: TILING_OPTIMAL,
            usage: USAGE_TRANSFER_DST | USAGE_SAMPLED,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
            initial_layout: LAYOUT_UNDEFINED,
        };
        let mut img: VkImage = 0;
        vk_ok("create-atlas", unsafe {
            (f.create_image)(dev, &ici, ptr::null(), &mut img)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        unsafe { (f.get_image_memory_requirements)(dev, img, &mut req) };
        // The atlas image is filled by a buffer→image copy from a staging
        // buffer and is never mapped, so it takes an IMAGE memory type, not
        // the host-visible one: on a discrete GPU this image's allowed types
        // are device-local only, and demanding host-visible memory here is
        // the second reason the RTX 2070 could not open (the first was the
        // colour image). v1's "host-visible throughout" held only because
        // every device it ran on — Intel iGPU, lavapipe — is unified memory.
        let ai = vkffi::VkMemoryAllocInfo::for_type(5, req.size, self.mem_type_image(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_image)(dev, img, ptr::null()) };
            return Err(format!("vulkan allocate-atlas failed: rc={r}"));
        }
        vk_ok("bind-atlas", unsafe {
            (f.bind_image_memory)(dev, img, mem, 0)
        })?;
        // Staging buffer with the texels.
        let (stg_buf, stg_mem) = self.make_readback_buffer_staged(want as u64)?;
        self.write_bytes(stg_mem, layers_rgba)?;
        // Record: UNDEFINED→DST → copy → DST→READ_ONLY.
        let (pool, cmd) = self.transient_cmd()?;
        let range = VkImageSubRange {
            aspect_mask: ASPECT_COLOR,
            base_mip_level: 0,
            level_count: 1,
            base_array_layer: 0,
            layer_count: nlayers,
        };
        let to_dst = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: 0,
            dst_access_mask: ACCESS_TRANSFER_WRITE,
            old_layout: LAYOUT_UNDEFINED,
            new_layout: LAYOUT_TRANSFER_DST,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd,
                STAGE_TOP,
                STAGE_TRANSFER,
                0,
                0,
                ptr::null(),
                0,
                ptr::null(),
                1,
                &to_dst,
            );
        }
        let copy = VkBufferImageCopy {
            buffer_offset: 0,
            buffer_row_length: 0,
            buffer_image_height: 0,
            image_subresource: VkImageSubLayers {
                aspect_mask: ASPECT_COLOR,
                mip_level: 0,
                base_array_layer: 0,
                layer_count: nlayers,
            },
            image_offset: VkOffset3D { x: 0, y: 0, z: 0 },
            image_extent: VkExtent3D {
                width: size,
                height: size,
                depth: 1,
            },
        };
        unsafe {
            (f.cmd_copy_buffer_to_image)(cmd, stg_buf, img, LAYOUT_TRANSFER_DST, 1, &copy);
        }
        let to_read = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_TRANSFER_WRITE,
            dst_access_mask: ACCESS_SHADER_READ,
            old_layout: LAYOUT_TRANSFER_DST,
            new_layout: LAYOUT_READ_ONLY,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd,
                STAGE_TRANSFER,
                STAGE_FRAG_SHADER,
                0,
                0,
                ptr::null(),
                0,
                ptr::null(),
                1,
                &to_read,
            );
        }
        self.submit_transient(pool, cmd)?;
        unsafe { (f.destroy_buffer)(dev, stg_buf, ptr::null()) };
        unsafe { (f.free_memory)(dev, stg_mem, ptr::null()) };
        let view = self.make_view(img, FORMAT_RGBA8, VIEW_TYPE_2D_ARRAY, ASPECT_COLOR, nlayers)?;
        self.atlases.push((img, mem, view));
        Ok((img, mem, view))
    }

    /// Release (destroy + untrack) an atlas previously returned by
    /// `upload_atlas`, so a new atlas can replace it without leaking.
    pub fn release_atlas(&mut self, img: VkImage, mem: VkDeviceMemory, view: VkImageView) {
        let f = &self.gf;
        let dev = self.od.dev;
        if dev.is_null() { return; }
        if let Some(pos) = self.atlases.iter().position(|e| e.0 == img && e.2 == view) {
            self.atlases.swap_remove(pos);
        }
        if view != 0 { unsafe { (f.destroy_image_view)(dev, view, ptr::null()) }; }
        if img != 0 { unsafe { (f.destroy_image)(dev, img, ptr::null()) }; }
        if mem != 0 { unsafe { (f.free_memory)(dev, mem, ptr::null()) }; }
    }

    /// A staging buffer is TRANSFER_SRC + host-visible; the readback
    /// helper makes TRANSFER_DST. Same memory, different usage bit.
    fn make_readback_buffer_staged(
        &self,
        bytes: u64,
    ) -> Result<(VkBuffer, VkDeviceMemory), String> {
        let f = &self.gf;
        let dev = self.dev();
        let bci = vkffi::VkBufferCreateInfo {
            s_type: 12,
            p_next: ptr::null(),
            flags: 0,
            size: bytes,
            usage: USAGE_TRANSFER_SRC,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
        };
        let mut buf: VkBuffer = 0;
        vk_ok("create-staging", unsafe {
            (f.create_buffer)(dev, &bci, ptr::null(), &mut buf)
        })?;
        let mut req = vkffi::VkMemoryReq::zero();
        unsafe { (f.get_buffer_memory_requirements)(dev, buf, &mut req) };
        let ai = vkffi::VkMemoryAllocInfo::for_type(5, req.size, self.mem_type(req.type_bits)?);
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(dev, &ai, ptr::null(), &mut mem) };
        if r != vkffi::VK_SUCCESS {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            return Err(format!("vulkan allocate-staging failed: rc={r}"));
        }
        vk_ok("bind-staging", unsafe {
            (f.bind_buffer_memory)(dev, buf, mem, 0)
        })?;
        Ok((buf, mem))
    }

    /// One transient command buffer, begun. Caller fills, then
    /// `submit_transient`.
    fn transient_cmd(&self) -> Result<(VkCommandPool, VkCommandBuffer), String> {
        let f = &self.gf;
        let dev = self.dev();
        let cpci = vkffi::VkCmdPoolCreateInfo {
            s_type: 39,
            p_next: ptr::null(),
            flags: 0,
            queue_family_index: self.od.family,
        };
        let mut pool: VkCommandPool = 0;
        vk_ok("transient-pool", unsafe {
            (f.create_command_pool)(dev, &cpci, ptr::null(), &mut pool)
        })?;
        let cai = vkffi::VkCmdAllocInfo {
            s_type: 40,
            p_next: ptr::null(),
            pool,
            level: 0,
            count: 1,
        };
        let mut cmd: VkCommandBuffer = ptr::null_mut();
        vk_ok("transient-cmd", unsafe {
            (f.allocate_command_buffers)(dev, &cai, &mut cmd)
        })?;
        let bi = vkffi::VkCmdBeginInfo {
            s_type: 42,
            p_next: ptr::null(),
            flags: CMD_ONE_TIME,
            p_inheritance_info: ptr::null(),
        };
        vk_ok("transient-begin", unsafe {
            (f.begin_command_buffer)(cmd, &bi)
        })?;
        Ok((pool, cmd))
    }

    fn submit_transient(&mut self, pool: VkCommandPool, cmd: VkCommandBuffer) -> Result<(), String> {
        let f = &self.gf;
        let dev = self.dev();
        vk_ok("transient-end", unsafe { (f.end_command_buffer)(cmd) })?;
        self.frame_submits += 1;
        let fci = vkffi::VkFenceCreateInfo {
            s_type: 8,
            p_next: ptr::null(),
            flags: 0,
        };
        let mut fence: VkFence = 0;
        vk_ok("transient-fence", unsafe {
            (f.create_fence)(dev, &fci, ptr::null(), &mut fence)
        })?;
        let si = vkffi::VkSubmitInfo {
            s_type: 4,
            p_next: ptr::null(),
            wait_count: 0,
            p_wait_sems: ptr::null(),
            p_wait_masks: ptr::null(),
            cmd_count: 1,
            p_cmds: &cmd,
            signal_count: 0,
            p_signal_sems: ptr::null(),
        };
        vk_ok("transient-submit", unsafe {
            (f.queue_submit)(self.od.queue, 1, &si, fence)
        })?;
        vk_ok("transient-wait", unsafe {
            (f.wait_for_fences)(dev, 1, &fence, 1, 30_000_000_000)
        })?;
        unsafe { (f.destroy_fence)(dev, fence, ptr::null()) };
        unsafe { (f.destroy_command_pool)(dev, pool, ptr::null()) };
        Ok(())
    }
}

impl RasterRunner {
    // ---- pipeline compile -----------------------------------------

    fn spv_hash(spv: &[u8]) -> u64 {
        let mut h: u64 = 0xcbf29ce484222325;
        for b in spv {
            h ^= *b as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
        h
    }

    fn make_module(&self, spv: &[u8]) -> Result<VkShaderModule, String> {
        if !spv.len().is_multiple_of(4) {
            return Err("SPIR-V length not a multiple of 4".to_string());
        }
        let smci = VkShaderModuleCreateInfo {
            s_type: 16,
            p_next: ptr::null(),
            flags: 0,
            code_size: spv.len(),
            p_code: spv.as_ptr() as *const u32,
        };
        let mut m: VkShaderModule = 0;
        vk_ok("shader-module", unsafe {
            (self.gf.create_shader_module)(self.dev(), &smci, ptr::null(), &mut m)
        })?;
        Ok(m)
    }

    /// Compile one pipeline. `kind`: 0 = blocks (36-vert triangle
    /// list, depth test on, no blending), 1 = overlay (4-vert strip,
    /// no depth test/write, src-alpha blending).
    ///
    /// Descriptor layout (both): binding 0 = records SSBO (vertex
    /// stage), binding 1 = atlas combined sampler (fragment stage).
    /// Push range: 48 bytes (cam0/cam1/cfg) for vertex+fragment.
    fn compile_pipe(
        &self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        kind: u32,
        with_attrs: bool,
    ) -> Result<CompiledPipe, String> { self.compile_pipe_rp(vert_spv, frag_spv, kind, with_attrs, self.render_pass) }
    #[allow(dead_code)]
    fn compile_pipe_wide_load(&mut self, vert_spv: &[u8], frag_spv: &[u8]) -> Result<CompiledPipe, String> {
        // Wide pipe for the CLEAR pass (same pass as normals) so it can be
        // drawn first in the same render pass. Drawing wide second (either
        // same pass or a LOAD second pass) produced no pixels on this
        // driver; wide-first then normal works.
        self.compile_pipe_rp(vert_spv, frag_spv, 3, false, self.render_pass)
    }
    fn compile_pipe_rp(
        &self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        kind: u32,
        with_attrs: bool,
        rp: VkRenderPass,
    ) -> Result<CompiledPipe, String> { self.compile_pipe_rp_geom(vert_spv, None, frag_spv, kind, with_attrs, rp) }
    fn compile_pipe_rp_geom(
        &self,
        vert_spv: &[u8],
        geom_spv: Option<&[u8]>,
        frag_spv: &[u8],
        kind: u32,
        with_attrs: bool,
        rp: VkRenderPass,
    ) -> Result<CompiledPipe, String> {
        let f = &self.gf;
        let dev = self.dev();
        let hash = Self::spv_hash(vert_spv)
            .wrapping_mul(31)
            .wrapping_add(match geom_spv { Some(g) => Self::spv_hash(g), None => 0 })
            .wrapping_mul(31)
            .wrapping_add(Self::spv_hash(frag_spv));
        let vert = self.make_module(vert_spv)?;
        let frag = self.make_module(frag_spv)?;
        let geom_mod = match geom_spv { Some(g) => Some(self.make_module(g)?), None => None };
        // Set layout: 0 = SSBO (vertex), 1 = combined sampler (fragment).
        // The OVERLAY vertex stage reads OvRecs from
        // set 0 binding 2 (fb_frag contract — binding 0 is the blocks
        // SSBO, unused by this pipeline). The layout MUST declare all
        // three bindings (0 = blocks SSBO, 1 = atlas, 2 = overlay
        // SSBO); the blocks pipeline leaves 2 unbound, the overlay
        // pipeline leaves 0 unbound. A 2-binding layout makes the
        // overlay vertex's `rec[gl_InstanceIndex]` read set 0 binding
        // 2 through a MISSING descriptor — segfault inside lavapipe's
        // draw (found: overlay-only dispatch crashed, blocks was
        // fine because ITS vertex reads binding 0 which existed).
        let ssbo_stages = if geom_mod.is_some() { STAGE_VERTEX | STAGE_GEOMETRY | STAGE_FRAGMENT } else { STAGE_VERTEX | STAGE_FRAGMENT };
        let bindings = [
            vkffi::VkSetLayoutBinding {
                binding: 0,
                descriptor_type: DESC_STORAGE_BUFFER,
                descriptor_count: 1,
                stage_flags: ssbo_stages,
                p_immutable_samplers: ptr::null(),
            },
            vkffi::VkSetLayoutBinding {
                binding: 1,
                descriptor_type: DESC_COMBINED_SAMPLER,
                descriptor_count: 1,
                stage_flags: STAGE_FRAGMENT,
                p_immutable_samplers: ptr::null(),
            },
            vkffi::VkSetLayoutBinding {
                binding: 2,
                descriptor_type: DESC_STORAGE_BUFFER,
                descriptor_count: 1,
                stage_flags: ssbo_stages,
                p_immutable_samplers: ptr::null(),
            },
        ];
        let slci = vkffi::VkSetLayoutCreateInfo {
            s_type: 32,
            p_next: ptr::null(),
            flags: 0,
            binding_count: 3,
            p_bindings: bindings.as_ptr(),
        };
        let mut set_layout: VkDescriptorSetLayout = 0;
        vk_ok("gfx-set-layout", unsafe {
            (f.create_descriptor_set_layout)(dev, &slci, ptr::null(), &mut set_layout)
        })?;
        let push = VkPushRange {
            stage_flags: ssbo_stages,
            offset: 0,
            // 48 bytes: the blocks/tris fragment stages read `cfg` at byte 32
            // (CRT/corrupt flags). Shrinking this to 32 left cfg outside the
            // declared push-constant range, so those flags read garbage and
            // the world rendered with random CRT/corrupt darkening.
            size: 48,
        };
        let plci = vkffi::VkPipelineLayoutCreateInfo {
            s_type: 30,
            p_next: ptr::null(),
            flags: 0,
            set_layout_count: 1,
            p_set_layouts: &set_layout,
            push_constant_range_count: 1,
            p_push_constant_ranges: &push as *const VkPushRange as *const c_void,
        };
        let mut pipe_layout: VkPipelineLayout = 0;
        vk_ok("gfx-pipe-layout", unsafe {
            (f.create_pipeline_layout)(dev, &plci, ptr::null(), &mut pipe_layout)
        })?;
        let main = CString::new("main").unwrap();
        let mkstage = |stage: u32, module: u64| VkStageInfo { s_type: STYPE_SHADER_STAGE_CREATE_INFO, p_next: ptr::null(), flags: 0, stage, module, p_name: main.as_ptr(), p_specialization_info: ptr::null() };
        let mut stages_buf: [VkStageInfo; 3] = [mkstage(0, 0), mkstage(0, 0), mkstage(0, 0)];
        stages_buf[0] = mkstage(STAGE_VERTEX, vert);
        let stage_count: u32;
        if let Some(gm) = geom_mod {
            stages_buf[1] = mkstage(STAGE_GEOMETRY, gm);
            stages_buf[2] = mkstage(STAGE_FRAGMENT, frag);
            stage_count = 3;
        } else {
            stages_buf[1] = mkstage(STAGE_FRAGMENT, frag);
            stage_count = 2;
        }
        let stages = &stages_buf[..];
        // Generated-stage pipelines read an interleaved vertex stream;
        // the blocks/overlay stages synthesise their vertices in-shader
        // from an SSBO, so they keep vertex input disabled.
        static BINDINGS: [VkVertexBindingDesc; 1] = [VkVertexBindingDesc {
            binding: 0,
            stride: STAGE_STRIDE,
            input_rate: 0, // VK_VERTEX_INPUT_RATE_VERTEX
        }];
        let bindings = &BINDINGS;
        let attrs = [
            VkVertexAttrDesc {
                location: 0,
                binding: 0,
                format: FMT_VEC3,
                offset: 0,
            },
            VkVertexAttrDesc {
                location: 1,
                binding: 0,
                format: FMT_VEC3,
                offset: 12,
            },
            VkVertexAttrDesc {
                location: 2,
                binding: 0,
                format: FMT_VEC2,
                offset: 24,
            },
        ];
        let vi = VkVertexInputCreateInfo {
            s_type: STYPE_VERTEX_INPUT_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            binding_count: if with_attrs { 1 } else { 0 },
            p_bindings: if with_attrs {
                bindings.as_ptr() as *const c_void
            } else {
                ptr::null()
            },
            attribute_count: if with_attrs { attrs.len() as u32 } else { 0 },
            p_attributes: if with_attrs {
                attrs.as_ptr() as *const c_void
            } else {
                ptr::null()
            },
        };
        // Both pipelines are triangle lists (the overlay stage
        // emits 6 verts = 2 explicit triangles; see above).
        let topo = TOPO_TRIANGLE_LIST;
        let ia = VkInputAssemblyCreateInfo {
            s_type: STYPE_INPUT_ASSEMBLY_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            topology: topo,
            primitive_restart_enable: 0,
        };
        let vp = VkViewport {
            x: 0.0,
            y: 0.0,
            width: self.width as f32,
            height: self.height as f32,
            min_depth: 0.0,
            max_depth: 1.0,
        };
        let sc = VkRect2D {
            offset: VkOffset2D { x: 0, y: 0 },
            extent: VkExtent2D {
                width: self.width,
                height: self.height,
            },
        };
        let vps = VkViewportCreateInfo {
            s_type: STYPE_VIEWPORT_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            viewport_count: 1,
            p_viewports: &vp,
            scissor_count: 1,
            p_scissors: &sc,
        };
        let rast = VkRasterCreateInfo {
            s_type: STYPE_RASTER_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            depth_clamp_enable: 0,
            rasterizer_discard_enable: 0,
            polygon_mode: POLYGON_FILL,
            /* NO RASTERIZER CULLING, and this is measured, not assumed.
             *
             * Physically the device should cull the faces fbdev.c culls:
             * a cube is convex and closed, so a face whose outward normal
             * points away from the eye cannot be visible from outside it.
             * fbdev.c does exactly that per face (FACE_N, drawn only when
             * the eye is on the outward side). The equivalent rasterizer
             * state was tried both ways and BOTH are wrong here, because
             * the pinned cube index list (36 uint16 indices, /dev/webgl/
             * buffer/cube) does not wind all twelve triangles consistently,
             * so a winding test culls visible faces: with CULL_BACK the
             * parity gate's known-good payload went from 0 to 40% structural
             * and a SINGLE cube from byte-identical to 49%; with CULL_FRONT,
             * 46% and 49%. Winding is therefore not usable to express
             * fbdev's face normal test on this mesh, and the pipeline goes
             * back to CULL_NONE.
             *
             * The one case where that difference is visible is an eye INSIDE
             * a cube -- see the eye-inside skip in fb_gpu_ffi.rs, which is
             * where the CPU's rule is reproduced.
             */
            cull_mode: CULL_NONE,
            front_face: FRONT_CCW,
            depth_bias_enable: 0,
            depth_bias_constant_factor: 0.0,
            depth_bias_clamp: 0.0,
            depth_bias_slope_factor: 0.0,
            line_width: 1.0,
        };
        let ms = VkMultisampleCreateInfo {
            s_type: STYPE_MULTISAMPLE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            rasterization_samples: 1,
            sample_shading_enable: 0,
            min_sample_shading: 0.0,
            p_sample_mask: ptr::null(),
            alpha_to_coverage_enable: 0,
            alpha_to_one_enable: 0,
        };
        let nodepth = std::env::var("SH2_FB_GPU_NODEPTH").map(|v| v != "0").unwrap_or(false);
        let no_stencil = VkStencilOpState {
            fail_op: 0,
            pass_op: 0,
            depth_fail_op: 0,
            compare_op: 0,
            compare_mask: 0,
            write_mask: 0,
            reference: 0,
        };
        // kind 0: depth test+write, opaque (blocks/tris normal)
        // kind 1: no depth, blend (overlay)
        // kind 2: no depth, opaque (generated stages)
        // kind 3: depth test, NO depth write, opaque (wide/no-write tris)
        let depth_test = (kind == 0 || kind == 3) && !nodepth;
        let depth_write = kind == 0 && !nodepth;
        let ds = VkDepthStencilCreateInfo {
            s_type: STYPE_DEPTH_STENCIL_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            depth_test_enable: if depth_test { 1 } else { 0 },
            depth_write_enable: if depth_write { 1 } else { 0 },
            // JS oracle uses LEQUAL (webgldev.js: depthFunc(LEQUAL)).
            depth_compare_op: 3, /* VK_COMPARE_OP_LESS_OR_EQUAL */
            depth_bounds_test_enable: 0,
            stencil_test_enable: 0,
            front: no_stencil,
            back: no_stencil,
            min_depth_bounds: 0.0,
            max_depth_bounds: 1.0,
        };
        // Blocks: opaque (blending off, full write mask). Overlay:
        // src-alpha blending (the layer composite at present).
        // Blocks and generated-stage pipelines write opaque pixels; only
        // the overlay pipeline blends (kind 1). The bridge's `putb` has no
        // alpha channel, so a stage fragment's alpha byte is 0 and
        // alpha-blending would make a correct frame invisible.
        // kind 1: src-alpha (normal HUD)
        // kind 4: destination-out (canvas clearRect / E record)
        // kind 5: zero/zero (C record: clear the HUD layer)
        // kind 6: premultiplied over (HUD layer -> world composite)
        let blend_att = match kind {
            1 => VkBlendAttachment {
                blend_enable: 1,
                src_color_blend_factor: BLEND_SRC_ALPHA,
                dst_color_blend_factor: BLEND_ONE_MINUS_SRC_ALPHA,
                color_blend_op: BLEND_ADD,
                src_alpha_blend_factor: BLEND_ONE,
                dst_alpha_blend_factor: BLEND_ONE_MINUS_SRC_ALPHA,
                alpha_blend_op: BLEND_ADD,
                color_write_mask: COLOR_R_BIT | COLOR_G_BIT | COLOR_B_BIT | COLOR_A_BIT,
            },
            4 => VkBlendAttachment {
                blend_enable: 1,
                src_color_blend_factor: BLEND_ZERO,
                dst_color_blend_factor: BLEND_ONE_MINUS_SRC_ALPHA,
                color_blend_op: BLEND_ADD,
                src_alpha_blend_factor: BLEND_ZERO,
                dst_alpha_blend_factor: BLEND_ONE_MINUS_SRC_ALPHA,
                alpha_blend_op: BLEND_ADD,
                color_write_mask: COLOR_R_BIT | COLOR_G_BIT | COLOR_B_BIT | COLOR_A_BIT,
            },
            5 => VkBlendAttachment {
                blend_enable: 1,
                src_color_blend_factor: BLEND_ZERO,
                dst_color_blend_factor: BLEND_ZERO,
                color_blend_op: BLEND_ADD,
                src_alpha_blend_factor: BLEND_ZERO,
                dst_alpha_blend_factor: BLEND_ZERO,
                alpha_blend_op: BLEND_ADD,
                color_write_mask: COLOR_R_BIT | COLOR_G_BIT | COLOR_B_BIT | COLOR_A_BIT,
            },
            // kind 6: premultiplied "over" (HUD layer composite). The layer
            // already holds c*a, so src colour is added as-is.
            6 => VkBlendAttachment {
                blend_enable: 1,
                src_color_blend_factor: BLEND_ONE,
                dst_color_blend_factor: BLEND_ONE_MINUS_SRC_ALPHA,
                color_blend_op: BLEND_ADD,
                src_alpha_blend_factor: BLEND_ONE,
                dst_alpha_blend_factor: BLEND_ONE_MINUS_SRC_ALPHA,
                alpha_blend_op: BLEND_ADD,
                color_write_mask: COLOR_R_BIT | COLOR_G_BIT | COLOR_B_BIT | COLOR_A_BIT,
            },
            _ => VkBlendAttachment {
                blend_enable: 0,
                src_color_blend_factor: BLEND_ONE,
                dst_color_blend_factor: BLEND_ZERO,
                color_blend_op: BLEND_ADD,
                src_alpha_blend_factor: BLEND_ONE,
                dst_alpha_blend_factor: BLEND_ZERO,
                alpha_blend_op: BLEND_ADD,
                color_write_mask: COLOR_R_BIT | COLOR_G_BIT | COLOR_B_BIT | COLOR_A_BIT,
            },
        };
        let cb = VkColorBlendCreateInfo {
            s_type: STYPE_COLOR_BLEND_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            logic_op_enable: 0,
            logic_op: 0,
            attachment_count: 1,
            p_attachments: &blend_att,
            blend_constants: [0.0; 4],
        };
        let gpci = VkGraphicsPipelineCreateInfo {
            s_type: STYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            stage_count,
            p_stages: stages.as_ptr(),
            p_vertex_input_state: &vi,
            p_input_assembly_state: &ia,
            p_tessellation_state: ptr::null(),
            p_viewport_state: &vps,
            p_rasterization_state: &rast,
            p_multisample_state: &ms,
            p_depth_stencil_state: &ds,
            p_color_blend_state: &cb,
            p_dynamic_state: ptr::null(),
            layout: pipe_layout,
            render_pass: rp,
            subpass: 0,
            base_handle: 0,
            base_index: -1,
        };
        let mut pipeline: VkPipeline = 0;
        vk_ok("create-graphics-pipeline", unsafe {
            (f.create_graphics_pipelines)(dev, 0, 1, &gpci, ptr::null(), &mut pipeline)
        })?;
        // Pool: 1 SSBO + 1 sampler.
        let sizes = [
            vkffi::VkPoolSize {
                ty: DESC_STORAGE_BUFFER,
                count: 2,
            },
            vkffi::VkPoolSize {
                ty: DESC_COMBINED_SAMPLER,
                count: 1,
            },
        ];
        let poolci = vkffi::VkPoolCreateInfo {
            s_type: 33,
            p_next: ptr::null(),
            flags: 0,
            max_sets: 1,
            pool_size_count: 2,
            p_pool_sizes: sizes.as_ptr(),
        };
        let mut pool: VkDescriptorPool = 0;
        vk_ok("gfx-desc-pool", unsafe {
            (f.create_descriptor_pool)(dev, &poolci, ptr::null(), &mut pool)
        })?;
        let alloc = vkffi::VkSetAllocInfo {
            s_type: 34,
            p_next: ptr::null(),
            pool,
            set_count: 1,
            p_set_layouts: &set_layout,
        };
        let mut set: VkDescriptorSet = 0;
        vk_ok("gfx-alloc-set", unsafe {
            (f.allocate_descriptor_sets)(dev, &alloc, &mut set)
        })?;
        Ok(CompiledPipe {
            hash,
            vert,
            frag,
            set_layout,
            pipe_layout,
            pipeline,
            pool,
            set,
        })
    }
}

impl RasterRunner {
    // ---- draw -------------------------------------------------------

    /// Bind one pipeline's descriptors: the records SSBO goes to
    /// binding 0 (blocks) or 2 (overlay) — `ssbo_binding` selects —
    /// and the atlas sampler always to binding 1. The layout always
    /// declares all three (see compile_pipe); the unbound SSBO slot
    /// is simply never written.
    fn bind_pipe_descriptors(
        &self,
        set: VkDescriptorSet,
        ssbo_binding: u32,
        ssbo: VkBuffer,
        ssbo_bytes: u64,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        self.bind_pipe_descriptors_sampler(set, ssbo_binding, ssbo, ssbo_bytes, atlas_view, self.sampler)
    }
    fn bind_pipe_descriptors_sampler(
        &self,
        set: VkDescriptorSet,
        ssbo_binding: u32,
        ssbo: VkBuffer,
        ssbo_bytes: u64,
        atlas_view: VkImageView,
        sampler: VkSampler,
    ) -> Result<(), String> {
        let f = &self.gf;
        let buf_info = vkffi::VkDescriptorBufferInfo {
            buffer: ssbo,
            offset: 0,
            range: ssbo_bytes,
        };
        let img_info = VkDescriptorImageInfo {
            sampler,
            image_view: atlas_view,
            image_layout: LAYOUT_READ_ONLY,
        };
        // VkWriteSet.p_image_info is *const c_void in vkffi — the
        // image info struct is layout-compatible (sampler/view/layout).
        let writes = [
            vkffi::VkWriteSet {
                s_type: 35,
                p_next: ptr::null(),
                dst_set: set,
                dst_binding: ssbo_binding,
                dst_array_element: 0,
                descriptor_count: 1,
                descriptor_type: DESC_STORAGE_BUFFER,
                p_image_info: ptr::null(),
                p_buffer_info: &buf_info as *const vkffi::VkDescriptorBufferInfo,
                p_texel_view: ptr::null(),
            },
            vkffi::VkWriteSet {
                s_type: 35,
                p_next: ptr::null(),
                dst_set: set,
                dst_binding: 1,
                dst_array_element: 0,
                descriptor_count: 1,
                descriptor_type: DESC_COMBINED_SAMPLER,
                p_image_info: &img_info as *const VkDescriptorImageInfo as *const c_void as *const c_void,
                p_buffer_info: ptr::null(),
                p_texel_view: ptr::null(),
            },
        ];
        unsafe {
            (f.update_descriptor_sets)(
                self.dev(),
                writes.len() as u32,
                writes.as_ptr(),
                0,
                ptr::null(),
            );
        }
        Ok(())
    }

    /// Draw the blocks pipeline: `records` = packed CubeRecs (12 f32
    /// each), `push` = camera + flags, `atlas_view` from
    /// `upload_atlas`. One instance per record, 36 verts each.
    /// Clears color+depth first (the frame start).
    pub fn draw_blocks(
        &mut self,
        _vert_spv: &[u8],
        _frag_spv: &[u8],
        records: &[f32],
        push: &PushConstants,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        // Hardware triangle path by default: the geometry stage clips in f64
        // and the fixed-function rasterizer fills at GPU speed, so a 4K frame
        // stays inside the 59 fps budget. `SH2_FB_HW=0` keeps the software
        // tris-in-fragment path for exact-pixel experiments.
        if std::env::var("SH2_FB_HW").map(|v| v != "0").unwrap_or(true) {
            const ORACLE_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/oracleblocks.vert.spv"));
            const ORACLE_GEOM: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/oracleclip.geom.spv"));
            const ORACLE_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/oracleblocks.frag.spv"));
            return self.draw_blocks_hw(
                ORACLE_VERT,
                ORACLE_GEOM,
                ORACLE_FRAG,
                records,
                push,
                atlas_view,
            );
        }
        // Software tris route (opt-out): build_tris_from_blocks clips in CLIP SPACE (f64)
        // exactly like the JS oracle's hardware clip — per-vertex w
        // clamp, z = w^2/64 — and the tris fragment stage writes the
        // screen-linear z_ndc as gl_FragDepth with LEQUAL. Host-side
        // clipping avoids this driver's float32 clip garbage on the
        // huge NDC coords of clamped behind-camera verts, which
        // mangled the legacy hardware path's left edge and ceiling.
        // Records and camera are in CPU world space (FFI does not
        // reflect them for this route).
        let prof = std::env::var("FB_PROF").is_ok();
        let t_build0 = std::time::Instant::now();
        let tris_i64 = Self::build_tris_from_blocks(
            records,
            push.cam0[0] as f64, push.cam0[1] as f64, push.cam0[2] as f64,
            push.cam0[3] as f64, push.cam1[0] as f64, push.cam1[1] as f64,
            push.cam1[2] as i32, push.cam1[3] as i32,
        );
        let t_build = t_build0.elapsed();
        if tris_i64.is_empty() { return Ok(()); }
        let tris_bytes: &[u8] = unsafe { std::slice::from_raw_parts(tris_i64.as_ptr() as *const u8, tris_i64.len() * 8) };
        let w = self.width; let h = self.height;
        let flags = push.cfg[0] as u32;
        let vw = push.cam1[2] as u32; let vh = push.cam1[3] as u32;
        let crack: i32 = 9;
        let clear = !self.frame_live;
        const TRIS_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/tris.vert.spv"));
        const TRIS_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/tris.frag.spv"));
        let t_draw0 = std::time::Instant::now();
        self.draw_tris_pass(tris_bytes, w, h, flags, vw, vh, crack, clear, TRIS_VERT, TRIS_FRAG, atlas_view)?;
        let t_draw = t_draw0.elapsed();
        if prof {
            eprintln!(
                "fbprof-sw build_tris={:.2}ms tris={} upload+draw={:.2}ms records={}",
                t_build.as_secs_f64() * 1e3,
                tris_i64.len() / 28,
                t_draw.as_secs_f64() * 1e3,
                records.len() / 12,
            );
        }
        self.frame_live = true;
        Ok(())
    }

    /// The record SSBO, grown geometrically and reused. Returns the buffer and
    /// its capacity; `blocks_map` is left pointing at the mapped memory.
    fn ensure_blocks_buf(&mut self, bytes: u64) -> Result<(VkBuffer, u64), String> {
        if let Some((buf, _mem, cap)) = self.blocks_buf {
            if cap >= bytes {
                return Ok((buf, cap));
            }
        }
        let cap = bytes.next_power_of_two().max(64 * 1024);
        let (buf, mem) = self.make_ssbo(cap)?;
        let f = self.gf;
        let dev = self.dev();
        let mut p: *mut c_void = ptr::null_mut();
        vk_ok("map-ssbo", unsafe {
            (f.map_memory)(dev, mem, 0, cap, 0, &mut p)
        })?;
        // Retire the old buffer behind the frame that still references it
        // (freed by free_frame_bufs after this frame's submit); a growth only
        // happens once per new payload size, so this costs nothing steady.
        if let Some((old_buf, old_mem, _)) = self.blocks_buf.replace((buf, mem, cap)) {
            self.release_record_buffer(old_buf, old_mem);
        }
        self.blocks_map = p;
        Ok((buf, cap))
    }

    /// Compile (and cache) the generated-stage pipeline without drawing —
    /// the isolation harness uses this to separate create-time faults
    /// from draw-time ones.
    pub fn precompile_stages(&mut self, vert_spv: &[u8], frag_spv: &[u8]) -> Result<(), String> {
        if self.stage_pipe.is_none() {
            let pipe = self.compile_pipe(vert_spv, frag_spv, 2, true)?;
            self.stage_pipe = Some(pipe);
        }
        Ok(())
    }

    /// Draw a **generated stage pair** (C2/C3 lifted from a bash program)
    /// into the same colour target the blocks path uses.
    ///
    /// `verts` is an interleaved device vertex stream:
    /// `aPosition`(vec3), `aShade`(vec3), `aUv`(vec2) — stride 32 — the
    /// layout `compile_pipe(.., with_attrs = true)` declares. The stages
    /// are the compiler's emitted 450 text compiled to SPIR-V; nothing
    /// here is hand-written per program. Clears colour+depth first.
    pub fn draw_stages(
        &mut self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        verts: &[f32],
        push: &PushConstants,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        self.draw_stages_inner(vert_spv, frag_spv, verts, push, atlas_view, true)
    }

    /// The same generated stage pair, drawn INTO the frame that is already
    /// there: colour is loaded (not cleared), depth is neither tested nor
    /// written (the stage pipeline is kind 2), so the quad composites over
    /// whatever the frame's earlier draws produced. This is what the
    /// host split uses: a stage split is one more draw in the frame, and
    /// the CPU firewall for that frame draws the same shape with the same
    /// colour. With nothing drawn yet there is no frame to load, so the
    /// first stage draw clears.
    pub fn draw_stages_over(
        &mut self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        verts: &[f32],
        push: &PushConstants,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        let clear = !self.frame_live;
        self.draw_stages_inner(vert_spv, frag_spv, verts, push, atlas_view, clear)
    }

    fn draw_stages_inner(
        &mut self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        verts: &[f32],
        push: &PushConstants,
        atlas_view: VkImageView,
        clear: bool,
    ) -> Result<(), String> {
        if verts.is_empty() || verts.len() % 8 != 0 {
            return Err(format!(
                "stage vertices {} are not whole aPosition/aShade/aUv tuples (8 f32)",
                verts.len()
            ));
        }
        self.frame_final_bgrx = false;
        let n = verts.len() / 8;
        if n > 65536 {
            return Err(format!("stage vertex count {n} too large"));
        }
        let hash = Self::spv_hash(vert_spv)
            .wrapping_mul(31)
            .wrapping_add(Self::spv_hash(frag_spv));
        let replace = match &self.stage_pipe {
            Some(p) => p.hash != hash,
            None => true,
        };
        if replace {
            let pipe = self.compile_pipe(vert_spv, frag_spv, 2, true)?;
            if let Some(old) = self.stage_pipe.take() {
                self.destroy_pipe(old);
            }
            self.stage_pipe = Some(pipe);
        }
        let bytes = verts.len() * 4;
        // STORAGE keeps the shared descriptor-set write valid; VERTEX is
        // what `vkCmdBindVertexBuffers` requires (binding a storage-only
        // buffer as vertex input faults lavapipe).
        let (vbo, mem) = self.make_buffer(bytes as u64, BUFFER_USAGE_STORAGE | 0x40)?;
        self.write_bytes(mem, unsafe {
            std::slice::from_raw_parts(verts.as_ptr() as *const u8, bytes)
        })?;
        let pipe = self.stage_pipe.as_ref().ok_or("stage pipe missing")?;
        let (pipeline, pipe_layout, set) = (pipe.pipeline, pipe.pipe_layout, pipe.set);
        // Binding 0 carries the vertex buffer (declared as a storage
        // buffer by the shared set layout; the stage never reads it),
        // binding 1 the atlas the fragment stage samples.
        self.bind_pipe_descriptors(set, 0, vbo, bytes as u64, atlas_view)?;
        self.record_stages_pass(pipeline, pipe_layout, set, push, vbo, n as u32, clear)?;
        self.frame_live = true;
        self.release_record_buffer(vbo, mem);
        Ok(())
    }

    /// Draw the overlay pipeline: `records` = packed OvRecs (12 f32
    /// each). Loads (does NOT clear) color — blends over blocks.
    /// One instance per record, 6 verts each (2 triangles).
    pub fn draw_overlay(
        &mut self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        records: &[f32],
        push: &PushConstants,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        if !records.len().is_multiple_of(OV_REC_WORDS) {
            return Err(format!(
                "overlay records {} not a multiple of {OV_REC_WORDS}",
                records.len()
            ));
        }
        self.frame_final_bgrx = false;
        let n = (records.len() / OV_REC_WORDS) as u32;
        if n == 0 {
            return Err("overlay: no records".to_string());
        }
        let hash = Self::spv_hash(vert_spv)
            .wrapping_mul(31)
            .wrapping_add(Self::spv_hash(frag_spv));
        let replace = match &self.overlay_pipe {
            Some(p) => p.hash != hash,
            None => true,
        };
        if replace {
            let pipe = self.compile_pipe(vert_spv, frag_spv, 1, false)?;
            if let Some(old) = self.overlay_pipe.take() {
                self.destroy_pipe(old);
            }
            self.overlay_pipe = Some(pipe);
        }
        let bytes = records.len() * 4;
        let (ssbo, mem) = self.make_ssbo(bytes as u64)?;
        self.write_bytes(mem, unsafe {
            std::slice::from_raw_parts(records.as_ptr() as *const u8, bytes)
        })?;
        let pipe_layout = self
            .overlay_pipe
            .as_ref()
            .ok_or("overlay pipe missing")?
            .pipe_layout;
        let pipe_set = self
            .overlay_pipe
            .as_ref()
            .ok_or("overlay pipe missing")?
            .set;
        let pipe_handle = self
            .overlay_pipe
            .as_ref()
            .ok_or("overlay pipe missing")?
            .pipeline;
        self.bind_pipe_descriptors(pipe_set, 2, ssbo, bytes as u64, atlas_view)?;
        self.record_overlay_pass(pipe_handle, pipe_layout, pipe_set, push, n)?;
        self.frame_live = true;
        self.release_record_buffer(ssbo, mem);
        Ok(())
    }

    /// Clear the HUD attachment inside its render pass.
    fn clear_hud_attachment(&self) {
        let f = self.gf;
        let att = VkClearAttachment {
            aspect_mask: 1, /* VK_IMAGE_ASPECT_COLOR_BIT */
            color_attachment: 0,
            clear_value: VkClearValue { color: [0.0; 4] },
        };
        let rect = VkClearRect {
            rect: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D { width: self.width, height: self.height },
            },
            base_array_layer: 0,
            layer_count: 1,
        };
        unsafe { (f.cmd_clear_attachments)(self.cmd, 1, &att, 1, &rect) };
    }

    /// Is the direct-HUD path active (`SH2_FB_GPU_HUD`)? When true the
    /// runtime's overlay record list is rasterized straight into the world
    /// colour image; the separate HUD layer + composite path is unused.
    pub fn hud_direct_enabled(&self) -> bool { self.hud_direct }

    /// Close the world render pass left open for direct HUD records. Every
    /// entry point that records into, resets, or submits `cmd` must call this
    /// first (a command buffer may not be reset or re-begun with a render
    /// pass still open).
    fn close_world_rp(&mut self) {
        if self.world_rp_open {
            let f = self.gf;
            unsafe { (f.cmd_end_render_pass)(self.cmd) };
            self.world_rp_open = false;
        }
    }

    /// Draw this frame's overlay records DIRECTLY into the world colour
    /// image (direct-HUD mode). Records join the world render pass left open
    /// by the blocks/stages draw, so the frame pays no extra render pass and
    /// no full-screen composite. If no world pass is open (HUD submitted
    /// before the world draw, or after one was closed), one LOAD pass is
    /// opened and closed around the records.
    ///
    /// Record semantics:
    ///   - normal records blend src-alpha over the world (kind 1), the same
    ///     result the CPU overlay produces in one pass and the HUD layer +
    ///     premultiplied composite produced in two;
    ///   - kind 3 (dst-out erase) and kind 4 (clear the HUD layer) are NOT
    ///     rasterized: the world — including every HUD pixel — is redrawn
    ///     each frame, so there is no stale HUD pixel to erase. The runtime
    ///     still uses its erase list to drop erased dynamic records and (in
    ///     direct mode) resubmits the complete static list, which is what
    ///     keeps the HUD faithful to the CPU layer's static-under-dynamic
    ///     model.
    pub fn draw_hud_direct(
        &mut self,
        vert_spv: &[u8],
        frag_spv: &[u8],
        records: &[f32],
        vw: u32,
        vh: u32,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        if records.is_empty() { return Ok(()); }
        if !records.len().is_multiple_of(OV_REC_WORDS) {
            return Err(format!("hud direct records {} not a multiple of {OV_REC_WORDS}", records.len()));
        }
        let n = records.len() / OV_REC_WORDS;
        // Drop erase/clear markers (see the doc comment) and pack the records
        // that do draw into a contiguous stream so gl_InstanceIndex lines up.
        let mut drawable: Vec<f32> = Vec::with_capacity(records.len());
        for i in 0..n {
            let base = i * OV_REC_WORDS;
            let kind = records[base + 9] as i32;
            if kind == 3 || kind == 4 { continue; }
            drawable.extend_from_slice(&records[base..base + OV_REC_WORDS]);
        }
        let dn = (drawable.len() / OV_REC_WORDS) as u32;
        if dn == 0 { return Ok(()); }
        let hash = Self::spv_hash(vert_spv).wrapping_mul(31).wrapping_add(Self::spv_hash(frag_spv));
        let replace = match &self.hud_direct_pipe { Some(p) => p.hash != hash, None => true };
        if replace {
            // Compiled against the world render pass (colour+depth): the HUD
            // records join that pass, so the pipeline must be built for it.
            // kind 1 = no depth test, src-alpha blend.
            let p = self.compile_pipe_rp(vert_spv, frag_spv, 1, false, self.render_pass)?;
            if let Some(old) = self.hud_direct_pipe.take() { self.retired_pipes.push(old); }
            self.hud_direct_pipe = Some(p);
        }
        let bytes = drawable.len() * 4;
        let (ssbo, mem) = self.make_ssbo(bytes as u64)?;
        self.write_bytes(mem, unsafe {
            std::slice::from_raw_parts(drawable.as_ptr() as *const u8, bytes)
        })?;
        let f = self.gf;
        let cmd = self.cmd;
        let opened_here = !self.world_rp_open;
        if opened_here {
            // Rare: no world pass to join. LOAD the colour image so the HUD
            // still composites over whatever the frame already holds.
            let (load_rp, load_fb) = self.ensure_load_pass()?;
            let rpbi = VkRenderPassBeginInfo {
                s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(),
                render_pass: load_rp, framebuffer: load_fb,
                render_area: VkRect2D {
                    offset: VkOffset2D { x: 0, y: 0 },
                    extent: VkExtent2D { width: self.width, height: self.height },
                },
                clear_value_count: 0, p_clear_values: ptr::null(),
            };
            unsafe { (f.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
            self.world_rp_open = true;
        }
        let push = PushConstants {
            cam0: [0.0; 4],
            cam1: [0.0, 0.0, vw as f32, vh as f32],
            cfg: [0; 4],
        };
        let (pipe, layout, set) = {
            let p = self.hud_direct_pipe.as_ref().ok_or("hud direct pipe missing")?;
            (p.pipeline, p.pipe_layout, p.set)
        };
        self.bind_pipe_descriptors_sampler(set, 2, ssbo, bytes as u64, atlas_view, self.sampler_linear)?;
        unsafe {
            (f.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, pipe);
            (f.cmd_bind_descriptor_sets)(cmd, BIND_GRAPHICS, layout, 0, 1, &set, 0, ptr::null());
            (f.cmd_push_constants)(cmd, layout, STAGE_VERTEX | STAGE_FRAG_SHADER, 0, 48,
                &push as *const PushConstants as *const c_void);
            (f.cmd_draw)(cmd, 6, dn, 0, 0);
        }
        if opened_here {
            unsafe { (f.cmd_end_render_pass)(cmd) };
            self.world_rp_open = false;
        }
        self.release_record_buffer(ssbo, mem);
        Ok(())
    }

    /// Render the generic overlay records into the HUD layer on the GPU.
    /// `records` = OvRecs (12 f32 each); kind 3 = erase (dst-out blend),
    /// kind 4 = clear (zero blend), everything else = normal src-alpha.
    pub fn draw_hud_overlay(&mut self, vert_spv: &[u8], frag_spv: &[u8],
                            records: &[f32], vw: u32, vh: u32,
                            atlas_view: VkImageView) -> Result<(), String> {
        self.close_world_rp();
        if records.is_empty() { return Ok(()); }
        if !records.len().is_multiple_of(OV_REC_WORDS) {
            return Err(format!("hud overlay records {} not a multiple of {OV_REC_WORDS}", records.len()));
        }
        let n = (records.len() / OV_REC_WORDS) as u32;
        let hash = Self::spv_hash(vert_spv).wrapping_mul(31).wrapping_add(Self::spv_hash(frag_spv));
        let replace = match &self.hud_pipe { Some(p) => p.hash != hash, None => true };
        if replace {
            let p = self.compile_pipe_rp(vert_spv, frag_spv, 1, false, self.hud_rp)?;
            if let Some(old) = self.hud_pipe.take() { self.retired_pipes.push(old); }
            self.hud_pipe = Some(p);
            let p = self.compile_pipe_rp(vert_spv, frag_spv, 4, false, self.hud_rp)?;
            if let Some(old) = self.hud_erase_pipe.take() { self.retired_pipes.push(old); }
            self.hud_erase_pipe = Some(p);
        }
        let bytes = records.len() * 4;
        let (ssbo, mem) = self.make_ssbo(bytes as u64)?;
        self.write_bytes(mem, unsafe {
            std::slice::from_raw_parts(records.as_ptr() as *const u8, bytes)
        })?;
        let f = self.gf;
        let cmd = self.cmd;
        // Transition the HUD image to COLOR_OPTIMAL for the render pass,
        // from whatever layout the previous pass left it in (UNDEFINED on
        // the first use, READ_ONLY after every composite_hud /
        // upload_rgba_to_hud). The hud render pass declares COLOR_OPTIMAL as
        // its initial layout, so this barrier is required on EVERY call, not
        // just the first: a composite moved the image to READ_ONLY, and
        // beginning the pass in the wrong layout is undefined behaviour.
        {
            let old_layout = self.hud_layout;
            let range = VkImageSubRange {
                aspect_mask: ASPECT_COLOR, base_mip_level: 0, level_count: 1,
                base_array_layer: 0, layer_count: 1,
            };
            let bar = VkImageBarrier {
                s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
                src_access_mask: if old_layout == LAYOUT_UNDEFINED { 0 } else { ACCESS_SHADER_READ | ACCESS_COLOR_WRITE },
                dst_access_mask: ACCESS_COLOR_WRITE,
                old_layout,
                new_layout: LAYOUT_COLOR_OPTIMAL,
                src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
                image: self.hud_img, subresource_range: range,
            };
            unsafe {
                (f.cmd_pipeline_barrier)(cmd,
                    if old_layout == LAYOUT_UNDEFINED { STAGE_TOP } else { STAGE_FRAG_SHADER | STAGE_COLOR_OUTPUT },
                    STAGE_COLOR_OUTPUT, 0, 0, ptr::null(), 0, ptr::null(), 1, &bar);
            }
            self.hud_inited = true;
            self.hud_layout = LAYOUT_COLOR_OPTIMAL;
        }
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(),
            render_pass: self.hud_rp, framebuffer: self.hud_fb,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D { width: self.width, height: self.height },
            },
            clear_value_count: 0, p_clear_values: ptr::null(),
        };
        unsafe { (f.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
        if self.hud_need_clear { self.clear_hud_attachment(); self.hud_need_clear = false; }
        let push = PushConstants {
            cam0: [0.0; 4],
            cam1: [0.0, 0.0, vw as f32, vh as f32],
            cfg: [0; 4],
        };
        let mut i: u32 = 0;
        while i < n {
            let kind = records[(i as usize) * OV_REC_WORDS + 9] as i32;
            if kind == 4 { self.clear_hud_attachment(); i += 1; continue; }
            let (pipe, layout, set) = {
                let p = if kind == 3 { self.hud_erase_pipe.as_ref() } else { self.hud_pipe.as_ref() };
                let p = p.ok_or("hud overlay pipe missing")?;
                (p.pipeline, p.pipe_layout, p.set)
            };
            self.bind_pipe_descriptors_sampler(set, 2, ssbo, bytes as u64, atlas_view, self.sampler_linear)?;
            unsafe {
                (f.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, pipe);
                (f.cmd_bind_descriptor_sets)(cmd, BIND_GRAPHICS, layout, 0, 1, &set, 0, ptr::null());
                (f.cmd_push_constants)(cmd, layout, STAGE_VERTEX | STAGE_FRAG_SHADER, 0, 48,
                    &push as *const PushConstants as *const c_void);
                (f.cmd_draw)(cmd, 6, 1, 0, i);
            }
            i += 1;
        }
        unsafe { (f.cmd_end_render_pass)(cmd) };
        self.release_record_buffer(ssbo, mem);
        Ok(())
    }

    /// Request the HUD layer be composited over the world colour image.
    ///
    /// DEFERRED: overlay records can arrive in several payloads per frame
    /// (the game emits hundreds), and blending the cumulative HUD layer onto
    /// the world after each payload re-blends every earlier element — the
    /// observed "HUD colours go dark/blocky". This records the request (and
    /// the shader pair) and the actual single fullscreen pass runs at frame
    /// end (`flush_hud_composite`), so each frame composites exactly once
    /// and erase (kind 3) still sees the whole layer.
    pub fn composite_hud(&mut self, vert_spv: &[u8], frag_spv: &[u8]) -> Result<(), String> {
        if !self.hud_composite_pending {
            self.hud_comp_vert.clear();
            self.hud_comp_vert.extend_from_slice(vert_spv);
            self.hud_comp_frag.clear();
            self.hud_comp_frag.extend_from_slice(frag_spv);
        }
        self.hud_composite_pending = true;
        Ok(())
    }

    /// Run the deferred HUD composite now (one textured fullscreen pass,
    /// premultiplied alpha). Safe to call when nothing is pending.
    fn flush_hud_composite(&mut self) -> Result<(), String> {
        self.close_world_rp();
        if !self.hud_composite_pending {
            return Ok(());
        }
        self.hud_composite_pending = false;
        if !self.hud_inited {
            // Nothing was ever drawn into the HUD layer; compositing it
            // would sample an uninitialised image. A transparent layer is a
            // no-op.
            self.hud_comp_vert.clear();
            self.hud_comp_frag.clear();
            return Ok(());
        }
        let vert_spv = std::mem::take(&mut self.hud_comp_vert);
        let frag_spv = std::mem::take(&mut self.hud_comp_frag);
        let (vert_spv, frag_spv) = (vert_spv.as_slice(), frag_spv.as_slice());
        let (load_rp, load_fb) = self.ensure_load_pass()?;
        let hash = Self::spv_hash(vert_spv).wrapping_mul(31).wrapping_add(Self::spv_hash(frag_spv));
        let replace = match &self.hud_comp_pipe { Some(p) => p.hash != hash, None => true };
        if replace {
            // kind 6 = premultiplied-alpha composite. The HUD layer stores
            // PREMULTIPLIED colour (every record blended with
            // SRC_ALPHA/ONE_MINUS_SRC_ALPHA into a transparent clear leaves
            // rgb = c*a, a = a), so compositing it over the world must use
            // (ONE, ONE_MINUS_SRC_ALPHA). Using ordinary src-alpha here
            // multiplied alpha twice and made every HUD colour too dark.
            let p = self.compile_pipe_rp(vert_spv, frag_spv, 6, false, load_rp)?;
            let info = VkDescriptorImageInfo {
                sampler: self.sampler,
                image_view: self.hud_view,
                image_layout: LAYOUT_READ_ONLY,
            };
            let wr = vkffi::VkWriteSet {
                s_type: 35, p_next: ptr::null(),
                dst_set: p.set, dst_binding: 1, dst_array_element: 0,
                descriptor_count: 1, descriptor_type: DESC_COMBINED_SAMPLER,
                p_image_info: &info as *const VkDescriptorImageInfo as *const c_void,
                p_buffer_info: ptr::null(), p_texel_view: ptr::null(),
            };
            unsafe { (self.gf.update_descriptor_sets)(self.dev(), 1, &wr, 0, ptr::null()) };
            if let Some(old) = self.hud_comp_pipe.take() { self.retired_pipes.push(old); }
            self.hud_comp_pipe = Some(p);
        }
        let f = self.gf;
        let cmd = self.cmd;
        {
            let range = VkImageSubRange {
                aspect_mask: ASPECT_COLOR, base_mip_level: 0, level_count: 1,
                base_array_layer: 0, layer_count: 1,
            };
            let bar = VkImageBarrier {
                s_type: STYPE_IMAGE_BARRIER, p_next: ptr::null(),
                src_access_mask: ACCESS_COLOR_WRITE, dst_access_mask: ACCESS_SHADER_READ,
                old_layout: self.hud_layout, new_layout: LAYOUT_READ_ONLY,
                src_queue_family_index: u32::MAX, dst_queue_family_index: u32::MAX,
                image: self.hud_img, subresource_range: range,
            };
            unsafe {
                (f.cmd_pipeline_barrier)(cmd, STAGE_COLOR_OUTPUT, STAGE_FRAG_SHADER, 0, 0,
                    ptr::null(), 0, ptr::null(), 1, &bar);
            }
            self.hud_layout = LAYOUT_READ_ONLY;
        }
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(),
            render_pass: load_rp, framebuffer: load_fb,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D { width: self.width, height: self.height },
            },
            clear_value_count: 0, p_clear_values: ptr::null(),
        };
        unsafe { (f.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
        let p = self.hud_comp_pipe.as_ref().ok_or("hud composite pipe missing")?;
        let (pipe, layout, set) = (p.pipeline, p.pipe_layout, p.set);
        unsafe {
            (f.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, pipe);
            (f.cmd_bind_descriptor_sets)(cmd, BIND_GRAPHICS, layout, 0, 1, &set, 0, ptr::null());
            (f.cmd_draw)(cmd, 3, 1, 0, 0);
        }
        unsafe { (f.cmd_end_render_pass)(cmd) };
        Ok(())
    }

    /// The LOAD render pass + framebuffer sharing the runner's
    /// attachments: colour keeps the pixels already in the target, depth
    /// is loaded and never written. Created once per runner and cached —
    /// a per-pass create/destroy cycle segfaults lavapipe on the second
    /// runner teardown in the process (same lazy-free class as the
    /// descriptor-pool fault: render-pass objects carry attachment
    /// references the driver frees late).
    fn ensure_load_pass(&mut self) -> Result<(VkRenderPass, VkFramebuffer), String> {
        let cached: Option<(VkRenderPass, VkFramebuffer)> = unsafe {
            let rp = *std::ptr::addr_of!(self.load_rp);
            let fb = *std::ptr::addr_of!(self.load_fb);
            rp.zip(fb)
        };
        if let Some(pair) = cached {
            return Ok(pair);
        }
        let color_att = VkAttachmentDesc {
            flags: 0,
            format: self.color_format(),
            samples: 1,
            load_op: 0, // LOAD = 0
            store_op: STORE_STORE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_COLOR_OPTIMAL,
            final_layout: LAYOUT_COLOR_OPTIMAL,
        };
        let depth_att = VkAttachmentDesc {
            flags: 0,
            format: FORMAT_D32,
            samples: 1,
            load_op: 0, // LOAD
            store_op: STORE_DONT_CARE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_DEPTH_OPTIMAL,
            final_layout: LAYOUT_DEPTH_OPTIMAL,
        };
        let atts = [color_att, depth_att];
        let color_ref = VkAttachmentRef {
            attachment: 0,
            layout: LAYOUT_COLOR_OPTIMAL,
        };
        let depth_ref = VkAttachmentRef {
            attachment: 1,
            layout: LAYOUT_DEPTH_OPTIMAL,
        };
        let subpass = VkSubpassDesc {
            flags: 0,
            pipeline_bind_point: BIND_GRAPHICS,
            input_attachment_count: 0,
            p_input_attachments: ptr::null(),
            color_attachment_count: 1,
            p_color_attachments: &color_ref,
            p_resolve_attachments: ptr::null(),
            p_depth_stencil_attachment: &depth_ref,
            preserve_attachment_count: 0,
            p_preserve_attachments: ptr::null(),
        };
        let rpci = VkRenderPassCreateInfo {
            s_type: STYPE_RENDER_PASS_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            attachment_count: 2,
            p_attachments: atts.as_ptr(),
            subpass_count: 1,
            p_subpasses: &subpass,
            dependency_count: 0,
            p_dependencies: ptr::null(),
        };
        let (nrp, nfb) = Self::make_load_pass(
            self.gf,
            self.dev(),
            &rpci,
            self.color_view,
            self.depth_view,
            self.width,
            self.height,
        )?;
        self.load_rp = Some(nrp);
        self.load_fb = Some(nfb);
        Ok((nrp, nfb))
    }


    /// Hardware-triangle blocks draw: the FULL oracle vertex program
    /// verbatim (in `oracleblocks.vert.glsl`, overlay branch included)
    /// draws the un-clipped cubes; hardware clip/perspective setup
    /// reproduce the oracle's ANGLE/Mesa behaviour. Records are MILLI
    /// scales (parser) -> world units for U.uScale (the oracle JS sets
    /// world units and the VS re-derives milli). Wide records draw
    /// first with kind 3 (depth test, no write — the oracle backdrop);
    /// both groups share ONE SSBO ([wide..., normal...]) addressed by
    /// firstInstance, so a batched frame's deferred submit still reads
    /// the right records for both passes. Push layout [cam.xyz,yawDeg,
    /// shift,flags,vw,vh] (32 B) recovers yaw degrees via atan2 so the
    /// in-shader milli/radian chain reproduces the oracle. The VS
    /// negates clip x after the oracle chain: Vulkan's Y-down frame
    /// already un-flips the oracle's Y, and the mirrored readback flips
    /// both axes, so negating X lands the frame unmirrored (measured).
    pub fn draw_blocks_hw(
        &mut self,
        vert_spv: &[u8],
        geom_spv: &[u8],
        frag_spv: &[u8],
        records: &[f32],
        push: &PushConstants,
        atlas_view: VkImageView,
    ) -> Result<(), String> {
        if !records.len().is_multiple_of(CUBE_REC_WORDS) {
            return Err(format!("hw blocks records {} not a multiple of {CUBE_REC_WORDS}", records.len()));
        }
        let n_total = records.len() / CUBE_REC_WORDS;
        if n_total == 0 { return Err("hw blocks: no records".to_string()); }
        let hash = Self::spv_hash(vert_spv).wrapping_mul(31).wrapping_add(Self::spv_hash(geom_spv)).wrapping_mul(31).wrapping_add(Self::spv_hash(frag_spv));
        if match &self.hw_pipe { Some(p) => p.hash != hash, None => true } {
            let pipe = self.compile_pipe_rp_geom(vert_spv, Some(geom_spv), frag_spv, 0, false, self.render_pass)?;
            if let Some(old) = self.hw_pipe.take() { self.destroy_pipe(old); }
            self.hw_pipe = Some(pipe);
            if let Some(old) = self.hw_pipe_wide.take() { self.destroy_pipe(old); }
        }
        if self.hw_pipe_wide.is_none() {
            let wp = self.compile_pipe_rp_geom(vert_spv, Some(geom_spv), frag_spv, 3, false, self.render_pass)?;
            self.hw_pipe_wide = Some(wp);
        }
        let wide_x = crate::devices::fb_wide_x_milli().unwrap_or(1100) as f32;
        let prof = std::env::var("FB_PROF").is_ok();
        let no_cull = std::env::var_os("SH2_FB_NO_CULL").is_some();
        let t_build0 = std::time::Instant::now();
        let proj_x = FB_PROG_PROJ_XNUM as f64 / FB_PROG_PROJ_XDEN as f64;
        let proj_y = FB_PROG_PROJ_YNUM as f64 / FB_PROG_PROJ_YDEN as f64;
        let cam_x = push.cam0[0] as f64;
        let cam_y = push.cam0[1] as f64;
        let cam_z = push.cam0[2] as f64;
        let cos_yaw = push.cam0[3] as f64;
        let sin_yaw = push.cam1[0] as f64;
        let shift = push.cam1[1] as f64;
        let mut wide: Vec<f32> = Vec::new();
        let mut norm: Vec<f32> = Vec::new();
        let mut culled_blocks: u32 = 0;
        for rec in records.chunks_exact(CUBE_REC_WORDS) {
            let (ox, oy, oz) = (rec[0] as f64, rec[1] as f64, rec[2] as f64);
            let (sx, sy, sz) = (rec[3] as f64, rec[4] as f64, rec[5] as f64);
            if !no_cull && Self::block_culled_by_frustum(
                ox, oy, oz, sx, sy, sz,
                cam_x, cam_y, cam_z, cos_yaw, sin_yaw, shift,
                proj_x, proj_y,
            ) {
                culled_blocks += 1;
                continue;
            }
            if rec[3] > wide_x { wide.extend_from_slice(rec); } else { norm.extend_from_slice(rec); }
        }
        let wide_n = (wide.len() / CUBE_REC_WORDS) as u32;
        let norm_n = (norm.len() / CUBE_REC_WORDS) as u32;
        let mut all: Vec<f32> = Vec::with_capacity(wide.len() + norm.len());
        all.extend_from_slice(&wide);
        all.extend_from_slice(&norm);
        for rec in all.chunks_exact_mut(CUBE_REC_WORDS) {
            rec[3] = (rec[3] as f64 / 1000.0) as f32;
            rec[4] = (rec[4] as f64 / 1000.0) as f32;
            rec[5] = (rec[5] as f64 / 1000.0) as f32;
        }
        let t_build = t_build0.elapsed();
        if std::env::var("SH2_HW_DEBUG").is_ok() {
            use std::io::Write;
            if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open("/tmp/hwdraw.log") {
                let _ = writeln!(f, "HW n={} wide={} norm={} cam0={:?} cam1={:?} cfg={:?} rec0={:?}", n_total, wide_n, norm_n, push.cam0, push.cam1, push.cfg, &all[..12.min(all.len())]);
            }
        }
        let bytes = all.len() * 4;
        let (ssbo, cap) = self.ensure_blocks_buf(bytes as u64)?;
        if self.blocks_map.is_null() { return Err("hw: record buffer is not mapped".to_string()); }
        let t_upload0 = std::time::Instant::now();
        unsafe { std::ptr::copy_nonoverlapping(all.as_ptr() as *const u8, self.blocks_map as *mut u8, bytes); }
        let pc = build_hw_push(push);
        let clear = !self.frame_live;
        let mut groups: Vec<(VkPipeline, VkPipelineLayout, VkDescriptorSet, u32, u32)> = Vec::new();
        if wide_n > 0 {
            let (pipe, layout, set) = { let p = self.hw_pipe_wide.as_ref().ok_or("hw wide pipe missing")?; (p.pipeline, p.pipe_layout, p.set) };
            self.bind_pipe_descriptors(set, 0, ssbo, cap, atlas_view)?;
            groups.push((pipe, layout, set, wide_n, 0));
        }
        if norm_n > 0 {
            let (pipe, layout, set) = { let p = self.hw_pipe.as_ref().ok_or("hw pipe missing")?; (p.pipeline, p.pipe_layout, p.set) };
            self.bind_pipe_descriptors(set, 0, ssbo, cap, atlas_view)?;
            groups.push((pipe, layout, set, norm_n, wide_n));
        }
        let t_upload = t_upload0.elapsed();
        let t_draw0 = std::time::Instant::now();
        self.record_hw_groups(&groups, &pc, clear)?;
        let t_draw = t_draw0.elapsed();
        if prof {
            eprintln!(
                "fbprof-hw build+cull={:.2}ms upload+bind={:.2}ms record={:.2}ms records={} culled={} kept={} wide={} norm={}",
                t_build.as_secs_f64() * 1e3,
                t_upload.as_secs_f64() * 1e3,
                t_draw.as_secs_f64() * 1e3,
                n_total,
                culled_blocks,
                wide_n + norm_n,
                wide_n,
                norm_n,
            );
        }
        self.frame_live = true;
        Ok(())
    }

    /// Record the hardware blocks pipelines in ONE render pass. Wide and
    /// normal records use two pipelines (depth-write off/on), but switching
    /// pipelines inside one pass keeps the depth attachment live instead of
    /// loading undefined depth in a second pass.
    fn record_hw_groups(
        &mut self,
        groups: &[(VkPipeline, VkPipelineLayout, VkDescriptorSet, u32, u32)],
        pc: &[f32; 8],
        clear: bool,
    ) -> Result<(), String> {
        if groups.is_empty() { return Ok(()); }
        self.close_world_rp();
        let f = self.gf;
        let (render_pass, framebuffer) = if clear { (self.render_pass, self.framebuffer) } else { self.ensure_load_pass()? };
        if !self.frame_open {
            vk_ok("reset-cmd", unsafe { (f.reset_command_buffer)(self.cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo { s_type: 42, p_next: ptr::null(), flags: CMD_ONE_TIME, p_inheritance_info: ptr::null() };
            vk_ok("begin-cmd", unsafe { (f.begin_command_buffer)(self.cmd, &bi) })?;
        }
        let clears = [VkClearValue { color: [0.0, 0.0, 0.0, 1.0] }, VkClearValue { color: [1.0, 0.0, 0.0, 0.0] }];
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(),
            render_pass, framebuffer,
            render_area: VkRect2D { offset: VkOffset2D { x: 0, y: 0 }, extent: VkExtent2D { width: self.width, height: self.height } },
            clear_value_count: if clear { 2 } else { 0 },
            p_clear_values: if clear { clears.as_ptr() } else { ptr::null() },
        };
        unsafe { (f.cmd_begin_render_pass)(self.cmd, &rpbi, CONTENTS_INLINE) };
        let push_bytes: &[u8] = unsafe { std::slice::from_raw_parts(pc.as_ptr() as *const u8, 32) };
        for &(pipe, layout, set, n_instances, first_instance) in groups {
            unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, pipe) };
            unsafe { (f.cmd_bind_descriptor_sets)(self.cmd, BIND_GRAPHICS, layout, 0, 1, &set, 0, ptr::null()) };
            unsafe { (f.cmd_push_constants)(self.cmd, layout, STAGE_VERTEX | STAGE_GEOMETRY | STAGE_FRAGMENT, 0, 32, push_bytes.as_ptr() as *const c_void) };
            unsafe { (f.cmd_draw)(self.cmd, 36, n_instances, 0, first_instance) };
        }
        if self.hud_direct && self.frame_open {
            // Direct-HUD: keep the world pass open so this frame's HUD
            // records are appended to it (one pass for world+HUD). Only in a
            // batched frame — the per-draw path closes its command buffer
            // here and must end the pass first.
            self.world_rp_open = true;
        } else {
            unsafe { (f.cmd_end_render_pass)(self.cmd) };
        }
        if !self.frame_open {
            vk_ok("end-cmd", unsafe { (f.end_command_buffer)(self.cmd) })?;
            self.submit_cmd()?;
        }
        Ok(())
    }

    #[allow(dead_code)]
    fn record_hw_pass(
        &mut self,
        pipe: VkPipeline,
        pipe_layout: VkPipelineLayout,
        pipe_set: VkDescriptorSet,
        pc: &[f32; 8],
        n_instances: u32,
        first_instance: u32,
        clear: bool,
    ) -> Result<(), String> {
        self.close_world_rp();
        let f = self.gf;
        let (render_pass, framebuffer) = if clear { (self.render_pass, self.framebuffer) } else { self.ensure_load_pass()? };
        if !self.frame_open {
            vk_ok("reset-cmd", unsafe { (f.reset_command_buffer)(self.cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo { s_type: 42, p_next: ptr::null(), flags: CMD_ONE_TIME, p_inheritance_info: ptr::null() };
            vk_ok("begin-cmd", unsafe { (f.begin_command_buffer)(self.cmd, &bi) })?;
        }
        let clears = [VkClearValue { color: [0.0, 0.0, 0.0, 1.0] }, VkClearValue { color: [1.0, 0.0, 0.0, 0.0] }];
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO, p_next: ptr::null(), render_pass, framebuffer,
            render_area: VkRect2D { offset: VkOffset2D { x: 0, y: 0 }, extent: VkExtent2D { width: self.width, height: self.height } },
            clear_value_count: if clear { 2 } else { 0 },
            p_clear_values: if clear { clears.as_ptr() } else { ptr::null() },
        };
        // LOAD-pass begin: no clears, attachments keep prior contents.
        unsafe { (f.cmd_begin_render_pass)(self.cmd, &rpbi, CONTENTS_INLINE) };
        unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, pipe) };
        unsafe { (f.cmd_bind_descriptor_sets)(self.cmd, BIND_GRAPHICS, pipe_layout, 0, 1, &pipe_set, 0, ptr::null()); }
        let push_bytes: &[u8] = unsafe { std::slice::from_raw_parts(pc.as_ptr() as *const u8, 32) };
        unsafe { (f.cmd_push_constants)(self.cmd, pipe_layout, STAGE_VERTEX | STAGE_GEOMETRY | STAGE_FRAGMENT, 0, 32, push_bytes.as_ptr() as *const c_void); }
        unsafe { (f.cmd_draw)(self.cmd, 36, n_instances, 0, first_instance) };
        unsafe { (f.cmd_end_render_pass)(self.cmd) };
        if !self.frame_open {
            vk_ok("end-cmd", unsafe { (f.end_command_buffer)(self.cmd) })?;
            self.submit_cmd()?;
        }
        Ok(())
    }

    /// Record + submit the generated-stage pass: the same colour/depth
    /// target as the old blocks pass plus the vertex buffer bind.
    ///
    /// `clear` picks the frame start (the CLEAR pass) or a draw INTO the
    /// frame that is already there (the LOAD pass the overlay also uses).
    fn record_stages_pass(
        &mut self,
        pipe: VkPipeline,
        pipe_layout: VkPipelineLayout,
        pipe_set: VkDescriptorSet,
        push: &PushConstants,
        vbo: VkBuffer,
        n_verts: u32,
        clear: bool,
    ) -> Result<(), String> {
        self.close_world_rp();
        // GfxFns is Copy: a copy keeps `self` free for the LOAD-pass cache.
        let f = self.gf;
        let (render_pass, framebuffer) = if clear {
            (self.render_pass, self.framebuffer)
        } else {
            self.ensure_load_pass()?
        };
        if !self.frame_open {
            vk_ok("reset-cmd", unsafe {
                (f.reset_command_buffer)(self.cmd, 0)
            })?;
            let bi = vkffi::VkCmdBeginInfo {
                s_type: 42,
                p_next: ptr::null(),
                flags: CMD_ONE_TIME,
                p_inheritance_info: ptr::null(),
            };
            vk_ok("begin-cmd", unsafe {
                (f.begin_command_buffer)(self.cmd, &bi)
            })?;
        }
        let clears = [
            VkClearValue {
                color: [0.0, 0.0, 0.0, 1.0],
            },
            VkClearValue {
                color: [1.0, 0.0, 0.0, 0.0],
            },
        ];
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO,
            p_next: ptr::null(),
            render_pass,
            framebuffer,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D {
                    width: self.width,
                    height: self.height,
                },
            },
            clear_value_count: if clear { 2 } else { 0 },
            p_clear_values: if clear { clears.as_ptr() } else { ptr::null() },
        };
        unsafe { (f.cmd_begin_render_pass)(self.cmd, &rpbi, CONTENTS_INLINE) };
        unsafe { (f.cmd_bind_pipeline)(self.cmd, BIND_GRAPHICS, pipe) };
        unsafe {
            (f.cmd_bind_descriptor_sets)(
                self.cmd,
                BIND_GRAPHICS,
                pipe_layout,
                0,
                1,
                &pipe_set,
                0,
                ptr::null(),
            );
        }
        let offset = 0u64;
        unsafe {
            (f.cmd_bind_vertex_buffers)(self.cmd, 0, 1, &vbo as *const VkBuffer, &offset)
        };
        unsafe {
            (f.cmd_push_constants)(
                self.cmd,
                pipe_layout,
                STAGE_VERTEX | STAGE_FRAGMENT,
                0,
                48,
                push as *const PushConstants as *const c_void,
            );
        }
        unsafe { (f.cmd_draw)(self.cmd, n_verts, 1, 0, 0) };
        unsafe { (f.cmd_end_render_pass)(self.cmd) };
        if !self.frame_open {
            vk_ok("end-cmd", unsafe { (f.end_command_buffer)(self.cmd) })?;
            self.submit_cmd()?;
        }
        Ok(())
    }

    /// Create the LOAD render pass + framebuffer (no self — all
    /// inputs are hoisted copies, so the caller can store the
    /// result without aliasing).
    #[allow(clippy::too_many_arguments)]
    fn make_load_pass(
        gf: GfxFns,
        dev: VkDevice,
        rpci: &VkRenderPassCreateInfo,
        cv: VkImageView,
        dv: VkImageView,
        w: u32,
        h: u32,
    ) -> Result<(VkRenderPass, VkFramebuffer), String> {
        let mut load_rp: VkRenderPass = 0;
        vk_ok("create-load-pass", unsafe {
            (gf.create_render_pass)(dev, rpci, ptr::null(), &mut load_rp)
        })?;
        let views = [cv, dv];
        let fbci = VkFramebufferCreateInfo {
            s_type: STYPE_FRAMEBUFFER_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            render_pass: load_rp,
            attachment_count: 2,
            p_attachments: views.as_ptr(),
            width: w,
            height: h,
            layers: 1,
        };
        let mut load_fb: VkFramebuffer = 0;
        vk_ok("create-load-fb", unsafe {
            (gf.create_framebuffer)(dev, &fbci, ptr::null(), &mut load_fb)
        })?;
        Ok((load_rp, load_fb))
    }

    /// Record + submit the overlay pass (LOAD color, no depth write,
    /// triangle strip, src-alpha blend).
    fn record_overlay_pass(
        &mut self,
        pipe: VkPipeline,
        pipe_layout: VkPipelineLayout,
        pipe_set: VkDescriptorSet,
        push: &PushConstants,
        n_instances: u32,
    ) -> Result<(), String> {
        self.close_world_rp();
        // A LOAD render pass sharing the same attachments: color
        // keeps the blocks pixels, depth keeps testing off (the
        // overlay pipeline has depth test disabled anyway).
        let (load_rp, load_fb) = self.ensure_load_pass()?;
        // Hoist every self-read ABOVE the &mut cache stores
        // below (NLL keeps the shared borrows alive otherwise):
        // device + queue family values, command buffer, geometry,
        // views, and the function table (GfxFns is Copy).
        let dev = self.dev();
        let gf = self.gf;
        let cmd = self.cmd;
        let (w, h) = (self.width, self.height);
        let queue = self.od.queue;
        if !self.frame_open {
            vk_ok("reset-cmd", unsafe { (gf.reset_command_buffer)(cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo {
                s_type: 42,
                p_next: ptr::null(),
                flags: CMD_ONE_TIME,
                p_inheritance_info: ptr::null(),
            };
            vk_ok("begin-cmd", unsafe { (gf.begin_command_buffer)(cmd, &bi) })?;
        }
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO,
            p_next: ptr::null(),
            render_pass: load_rp,
            framebuffer: load_fb,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D {
                    width: w,
                    height: h,
                },
            },
            clear_value_count: 0,
            p_clear_values: ptr::null(),
        };
        unsafe { (gf.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
        unsafe { (gf.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, pipe) };
        unsafe {
            (gf.cmd_bind_descriptor_sets)(
                cmd,
                BIND_GRAPHICS,
                pipe_layout,
                0,
                1,
                &pipe_set,
                0,
                ptr::null(),
            );
        }
        unsafe {
            (gf.cmd_push_constants)(
                cmd,
                pipe_layout,
                STAGE_VERTEX | STAGE_FRAGMENT,
                0,
                48,
                push as *const PushConstants as *const c_void,
            );
        }
        // 6 verts: two explicit triangles (TL,TR,BR)+(TL,BR,BL) —
        // the vertex stage folds k=4,5 back to corners 2,3 (see
        // fb_frag::overlay_vertex; a 4-vert strip misinterpolates
        // on lavapipe).
        unsafe { (gf.cmd_draw)(cmd, 6, n_instances, 0, 0) };
        unsafe { (gf.cmd_end_render_pass)(cmd) };
        if !self.frame_open {
            vk_ok("end-cmd", unsafe { (gf.end_command_buffer)(cmd) })?;
            // Submit inline (not via submit_cmd): that helper takes
            // &self, whose shared borrow would span the cache stores.
            let fci = vkffi::VkFenceCreateInfo {
                s_type: 8,
                p_next: ptr::null(),
                flags: 0,
            };
            let mut fence: VkFence = 0;
            vk_ok("fence", unsafe {
                (gf.create_fence)(dev, &fci, ptr::null(), &mut fence)
            })?;
            let si = vkffi::VkSubmitInfo {
                s_type: 4,
                p_next: ptr::null(),
                wait_count: 0,
                p_wait_sems: ptr::null(),
                p_wait_masks: ptr::null(),
                cmd_count: 1,
                p_cmds: &cmd,
                signal_count: 0,
                p_signal_sems: ptr::null(),
            };
            vk_ok("submit", unsafe { (gf.queue_submit)(queue, 1, &si, fence) })?;
            vk_ok("wait-fence", unsafe {
                (gf.wait_for_fences)(dev, 1, &fence, 1, 30_000_000_000)
            })?;
            unsafe { (gf.destroy_fence)(dev, fence, ptr::null()) };
            self.frame_submits += 1;
        }
        Ok(())
    }

    /// Submit the current command buffer and leave the fence pending so CPU
    /// work can overlap with GPU execution. `wait_pending_fence` must be
    /// called before reading back or reusing frame resources.
    fn submit_cmd_async(&mut self) -> Result<(), String> {
        self.submit_cmd_async_sems(0, 0)
    }

    /// `submit_cmd_async` with an optional semaphore handoff: the submit
    /// waits `wait_sem` (0 = none) at COLOR_ATTACHMENT_OUTPUT and signals
    /// `signal_sem` (0 = none). The WSI present path uses it to chain
    /// swapchain-acquire → render → present without any CPU fence wait.
    fn submit_cmd_async_sems(
        &mut self,
        wait_sem: VkSemaphore,
        signal_sem: VkSemaphore,
    ) -> Result<(), String> {
        if self.pending_fence != 0 {
            self.wait_pending_fence()?;
        }
        let f = &self.gf;
        let dev = self.dev();
        self.frame_submits += 1;
        let fci = vkffi::VkFenceCreateInfo {
            s_type: 8,
            p_next: ptr::null(),
            flags: 0,
        };
        let mut fence: VkFence = 0;
        vk_ok("fence", unsafe {
            (f.create_fence)(dev, &fci, ptr::null(), &mut fence)
        })?;
        let wait_mask: u32 = STAGE_COLOR_OUTPUT;
        let si = vkffi::VkSubmitInfo {
            s_type: 4,
            p_next: ptr::null(),
            wait_count: if wait_sem != 0 { 1 } else { 0 },
            p_wait_sems: if wait_sem != 0 {
                &wait_sem as *const VkSemaphore as *const c_void
            } else {
                ptr::null()
            },
            p_wait_masks: if wait_sem != 0 { &wait_mask } else { ptr::null() },
            cmd_count: 1,
            p_cmds: &self.cmd,
            signal_count: if signal_sem != 0 { 1 } else { 0 },
            p_signal_sems: if signal_sem != 0 {
                &signal_sem as *const VkSemaphore as *const c_void
            } else {
                ptr::null()
            },
        };
        let sr = vk_ok("submit", unsafe {
            (f.queue_submit)(self.od.queue, 1, &si, fence)
        });
        if let Err(e) = sr {
            unsafe { (f.destroy_fence)(dev, fence, ptr::null()) };
            return Err(e);
        }
        self.pending_fence = fence;
        Ok(())
    }

    /// Wait for the last async submit, if any. Frees the fence but does NOT
    /// free frame buffers — the caller owns that ordering.
    fn wait_pending_fence(&mut self) -> Result<(), String> {
        let fence = self.pending_fence;
        if fence == 0 {
            return Ok(());
        }
        let f = &self.gf;
        let dev = self.dev();
        let r = vk_ok("wait-fence", unsafe {
            (f.wait_for_fences)(dev, 1, &fence, 1, 30_000_000_000)
        });
        unsafe { (f.destroy_fence)(dev, fence, ptr::null()) };
        self.pending_fence = 0;
        r
    }

    fn submit_cmd(&mut self) -> Result<(), String> {
        self.submit_cmd_async()?;
        self.wait_pending_fence()
    }

    // ---- readback ---------------------------------------------------

    /// Record "color image → `buf`" into `cmd`: COLOR_OPTIMAL → TRANSFER_SRC,
    /// copy, back to COLOR_OPTIMAL (so a later pass can LOAD the pixels).
    /// The per-draw readback and the batched frame share this, so a batched
    /// frame's pixels come from exactly the same recording.
    fn record_flip_pass(&mut self) -> Result<(), String> {
        self.close_world_rp();
        let (pipe, layout, set) = {
            let p = self.flip_pipe.as_ref().ok_or("flip pipe missing")?;
            (p.pipeline, p.pipe_layout, p.set)
        };
        let f = &self.gf;
        let cmd = self.cmd;
        let range = VkImageSubRange {
            aspect_mask: ASPECT_COLOR,
            base_mip_level: 0,
            level_count: 1,
            base_array_layer: 0,
            layer_count: 1,
        };
        let to_read = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_COLOR_WRITE,
            dst_access_mask: ACCESS_SHADER_READ,
            old_layout: LAYOUT_COLOR_OPTIMAL,
            new_layout: LAYOUT_READ_ONLY,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: self.color_img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd, STAGE_COLOR_OUTPUT, STAGE_FRAG_SHADER, 0, 0,
                ptr::null(), 0, ptr::null(), 1, &to_read,
            );
        }
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO,
            p_next: ptr::null(),
            render_pass: self.flip_rp,
            framebuffer: self.flip_fb,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent: VkExtent2D { width: self.width, height: self.height },
            },
            clear_value_count: 0,
            p_clear_values: ptr::null(),
        };
        unsafe { (f.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
        unsafe { (f.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, pipe) };
        unsafe { (f.cmd_bind_descriptor_sets)(cmd, BIND_GRAPHICS, layout, 0, 1, &set, 0, ptr::null()) };
        unsafe { (f.cmd_draw)(cmd, 3, 1, 0, 0) };
        unsafe { (f.cmd_end_render_pass)(cmd) };
        let to_color = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_SHADER_READ,
            dst_access_mask: ACCESS_COLOR_WRITE,
            old_layout: LAYOUT_READ_ONLY,
            new_layout: LAYOUT_COLOR_OPTIMAL,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: self.color_img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd, STAGE_FRAG_SHADER, STAGE_COLOR_OUTPUT, 0, 0,
                ptr::null(), 0, ptr::null(), 1, &to_color,
            );
        }
        Ok(())
    }

    fn record_readback_copy_img(&self, cmd: VkCommandBuffer, img: VkImage, buf: VkBuffer) {
        let f = &self.gf;
        let range = VkImageSubRange {
            aspect_mask: ASPECT_COLOR,
            base_mip_level: 0,
            level_count: 1,
            base_array_layer: 0,
            layer_count: 1,
        };
        let to_src = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_COLOR_WRITE,
            dst_access_mask: ACCESS_TRANSFER_READ,
            old_layout: LAYOUT_COLOR_OPTIMAL,
            new_layout: LAYOUT_TRANSFER_SRC,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd,
                STAGE_COLOR_OUTPUT,
                STAGE_TRANSFER,
                0,
                0,
                ptr::null(),
                0,
                ptr::null(),
                1,
                &to_src,
            );
        }
        let copy = VkBufferImageCopy {
            buffer_offset: 0,
            buffer_row_length: 0,
            buffer_image_height: 0,
            image_subresource: VkImageSubLayers {
                aspect_mask: ASPECT_COLOR,
                mip_level: 0,
                base_array_layer: 0,
                layer_count: 1,
            },
            image_offset: VkOffset3D { x: 0, y: 0, z: 0 },
            image_extent: VkExtent3D {
                width: self.width,
                height: self.height,
                depth: 1,
            },
        };
        unsafe {
            (f.cmd_copy_image_to_buffer)(cmd, img, LAYOUT_TRANSFER_SRC, buf, 1, &copy);
        }
        let back = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_TRANSFER_READ,
            dst_access_mask: ACCESS_COLOR_WRITE,
            old_layout: LAYOUT_TRANSFER_SRC,
            new_layout: LAYOUT_COLOR_OPTIMAL,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd,
                STAGE_TRANSFER,
                STAGE_COLOR_OUTPUT,
                0,
                0,
                ptr::null(),
                0,
                ptr::null(),
                1,
                &back,
            );
        }
    }

    /// Copy the color image to host memory as RGBA8 (row-major,
    /// top row first — Vulkan images are top-down here since the
    /// viewport is not flipped and no present transform applies).
    pub fn readback(&mut self) -> Result<Vec<u8>, String> {
        self.close_world_rp();
        let f = self.gf;
        let nbytes = (self.width as u64) * (self.height as u64) * 4;
        // Reuse the batched frame's cached readback staging buffer when one
        // is open; otherwise allocate a transient one (mirror of
        // end_frame_submit).
        let (buf, _mem) = self.ensure_frame_stage(nbytes)?;
        let (pool, cmd) = self.transient_cmd()?;
        // COLOR_OPTIMAL → TRANSFER_SRC.
        let range = VkImageSubRange {
            aspect_mask: ASPECT_COLOR,
            base_mip_level: 0,
            level_count: 1,
            base_array_layer: 0,
            layer_count: 1,
        };
        let to_src = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_COLOR_WRITE,
            dst_access_mask: ACCESS_TRANSFER_READ,
            old_layout: LAYOUT_COLOR_OPTIMAL,
            new_layout: LAYOUT_TRANSFER_SRC,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: self.color_img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd,
                STAGE_COLOR_OUTPUT,
                STAGE_TRANSFER,
                0,
                0,
                ptr::null(),
                0,
                ptr::null(),
                1,
                &to_src,
            );
        }
        let copy = VkBufferImageCopy {
            buffer_offset: 0,
            buffer_row_length: 0,
            buffer_image_height: 0,
            image_subresource: VkImageSubLayers {
                aspect_mask: ASPECT_COLOR,
                mip_level: 0,
                base_array_layer: 0,
                layer_count: 1,
            },
            image_offset: VkOffset3D { x: 0, y: 0, z: 0 },
            image_extent: VkExtent3D {
                width: self.width,
                height: self.height,
                depth: 1,
            },
        };
        unsafe {
            (f.cmd_copy_image_to_buffer)(cmd, self.color_img, LAYOUT_TRANSFER_SRC, buf, 1, &copy);
        }
        // TRANSFER_SRC → COLOR_OPTIMAL (so a subsequent overlay pass
        // can LOAD it back).
        let back = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_TRANSFER_READ,
            dst_access_mask: ACCESS_COLOR_WRITE,
            old_layout: LAYOUT_TRANSFER_SRC,
            new_layout: LAYOUT_COLOR_OPTIMAL,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: self.color_img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(
                cmd,
                STAGE_TRANSFER,
                STAGE_COLOR_OUTPUT,
                0,
                0,
                ptr::null(),
                0,
                ptr::null(),
                1,
                &back,
            );
        }
        self.submit_transient(pool, cmd)?;
        self.frame_final_bgrx = false;
        self.raw_stage_valid = true;
        self.raw_stage_seq = self.frame_seq;
        // Copy out of the persistent mapping (kept for the next frame).
        let p = self.map_frame_stage(nbytes)?;
        let mut out = vec![0u8; nbytes as usize];
        unsafe { std::ptr::copy_nonoverlapping(p as *const u8, out.as_mut_ptr(), nbytes as usize) };
        Ok(out)
    }

    /// Convert RGBA8 (row-major, top-down; as returned by `readback`) to
    /// BGRX bytes (B,G,R,X per pixel) for `FB0_DEV`/fbview-compatible
    /// framebuffer files. Alpha is discarded (X=255). Verify byte-order
    /// parity against `sh2perl/runtime/fbdev.c` and `tools/fbview.py`
    /// before wiring GPU readback into the live file-backed path.
    #[allow(dead_code)]
    pub fn rgba8_to_bgrx(rgba: &[u8]) -> Vec<u8> {
        let mut out = vec![0u8; rgba.len()];
        for (src, dst) in rgba.chunks_exact(4).zip(out.chunks_exact_mut(4)) {
            dst[0] = src[2]; // B
            dst[1] = src[1]; // G
            dst[2] = src[0]; // R
            dst[3] = 255;    // X
        }
        out
    }

    fn destroy_pipe(&self, p: CompiledPipe) {
        // Destroy in dependency order: the command pool owns the
        // descriptor set, the pipeline references layout + modules.
        // Pipeline first, pool last — destroying the pool while the
        // pipeline still references the layout faulted lavapipe on the
        // second runner teardown in the process (found by the
        // 4-iteration probe). Same order as the compute runner's
        // `evict_pipe`, which destroys its pool without faulting.
        let f = &self.gf;
        let dev = self.dev();
        unsafe { (f.destroy_pipeline)(dev, p.pipeline, ptr::null()) };
        unsafe { (f.destroy_shader_module)(dev, p.vert, ptr::null()) };
        unsafe { (f.destroy_shader_module)(dev, p.frag, ptr::null()) };
        unsafe { (f.destroy_pipeline_layout)(dev, p.pipe_layout, ptr::null()) };
        unsafe { (f.destroy_descriptor_set_layout)(dev, p.set_layout, ptr::null()) };
        unsafe { (f.destroy_descriptor_pool)(dev, p.pool, ptr::null()) };
        let _ = p.set;
    }
}

/// B8G8R8A8 (no per-pixel channel swap) unless `SH2_FB_GPU_BGRX=0`.
fn bgrx_noswap() -> bool {
    // B8G8R8A8 by default (see color_format): `SH2_FB_GPU_BGRX=0` asks for
    // the RGBA8 path, which has to swap channels per pixel.
    static NOSWAP: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *NOSWAP.get_or_init(|| {
        !std::env::var("SH2_FB_GPU_BGRX").map(|v| v == "0").unwrap_or(false)
    })
}

unsafe fn copy_bgrx_mirrored(src: *const u8, dst: *mut u8, w: usize, h: usize) {
    let stride = w * 4;
    let noswap = bgrx_noswap();
    #[cfg(target_arch = "x86_64")]
    if std::arch::is_x86_feature_detected!("avx2") {
        copy_bgrx_mirrored_avx2(src, dst, w, h, noswap);
        return;
    }
    for y in 0..h {
        // Read the source row ASCENDING: `src` may be a mapped write-combined
        // Vulkan buffer, where a backwards walk per row measured ~10x slower
        // than a sequential one. Only the RAM-side writes go backwards (the
        // horizontal mirror), which costs nothing.
        let srow = src.add((h - 1 - y) * stride);
        let drow = dst.add(y * stride);
        let mut d = drow.add(stride);
        // Both buffers are 4-byte aligned (malloc'd Vec / page-aligned Vulkan
        // mapping) and every offset here is a multiple of 4, so a plain u32
        // deref is valid. `read_unaligned` is NOT used: a debug build does not
        // inline it, so it becomes a function call + 4-byte memcpy PER PIXEL.
        debug_assert_eq!((srow as usize) % 4, 0);
        if noswap {
            // SSE2 reverse-row copy: 4 pixels per load/shuffle/store. The
            // source is read forwards (a WC mapping punishes backwards walks),
            // the RAM destination is written in reversed 16-byte chunks. This
            // is a big win on the 4K frame, and because intrinsics lower to the
            // same instructions even in a debug build, `play.sh --fps` keeps
            // its 4K headroom without needing a release driver.
            #[cfg(target_arch = "x86_64")]
            {
                use std::arch::x86_64::*;
                let chunks = w / 4;
                for c in 0..chunks {
                    let x = c * 4;
                    let v = _mm_loadu_si128(srow.add(x * 4) as *const __m128i);
                    let r = _mm_shuffle_epi32::<0x1B>(v);
                    let base = w - 4 - x;
                    _mm_storeu_si128(drow.add(base * 4) as *mut __m128i, r);
                }
                for x in (chunks * 4)..w {
                    let v = *(srow as *const u32).add(x);
                    *(drow as *mut u32).add(w - 1 - x) = v;
                }
            }
            #[cfg(not(target_arch = "x86_64"))]
            {
                for x in 0..w {
                    let v = *(srow as *const u32).add(x);
                    *(drow as *mut u32).add(w - 1 - x) = v;
                }
            }
        } else {
            for x in 0..w {
                let v = *(srow as *const u32).add(x);
                // RGBA bytes [R,G,B,A] -> BGRX bytes [B,G,R,255]. With a
                // B8G8R8A8 colour attachment the memory order is already
                // B,G,R,X, so only the row mirror is left.
                let bgra =
                    ((v & 0xFF) << 16) | (v & 0xFF00) | ((v >> 16) & 0xFF) | 0xFF00_0000;
                d = d.sub(4);
                *(d as *mut u32) = bgra;
            }
        }
    }
}

/// AVX2 mirror/convert: 8 pixels (32 bytes) per load/shuffle/store. The
/// horizontal mirror of 8 dwords is ONE `vpermd` (reversed index vector)
/// instead of a 128-bit lane swap plus a per-lane dword reverse; the
/// optional RGBA->BGRX channel swap is one byte shuffle plus an alpha OR.
///
/// STORES GO DOWN FROM THE ROW END, and the source is read ASCENDING: `src`
/// may be a mapped write-combined Vulkan buffer, where a backwards walk per
/// row measured ~10x slower than a sequential one.
///
/// STREAMING STORES NEED A 32-BYTE ALIGNED DESTINATION BLOCK, and the row's
/// blocks tile backwards from its END, so the address that matters is
/// `row_end`, not the row base. A row that is 16 mod 32 (a malloc'd or
/// calloc'd surface is 16-byte aligned) gets its top four pixels written
/// with one unaligned 16-byte store first, which re-aligns every block
/// below. The previous form tested `dst % 32` once for the whole image and
/// fell back to ordinary stores whenever it failed, so HALF of all allocator
/// layouts paid the read-for-ownership of the whole destination. Measured
/// (min of 15 rounds, both kernels on the same buffers, destination either
/// page-aligned or 16 mod 32):
///     3840x2160   5.84 -> 5.18 ms (1.13x)   |  10.38 -> 5.91 ms (1.76x)
///     1920x1080   1.22 -> 1.24 ms (1.00x)   |   2.23 -> 1.37 ms (1.63x)
///     1280x720    0.56 -> 0.55 ms (1.03x)   |   0.90 -> 0.60 ms (1.50x)
/// where the right-hand column is the 16-mod-32 destination the old code
/// could not stream into.
#[cfg(target_arch = "x86_64")]
#[target_feature(enable = "avx2")]
unsafe fn copy_bgrx_mirrored_avx2(src: *const u8, dst: *mut u8, w: usize, h: usize, noswap: bool) {
    use std::arch::x86_64::*;
    let stride = w * 4;
    let idx = _mm256_setr_epi32(7, 6, 5, 4, 3, 2, 1, 0);
    let mask = _mm256_setr_epi8(
        2, 1, 0, -128, 6, 5, 4, -128, 10, 9, 8, -128, 14, 13, 12, -128,
        2, 1, 0, -128, 6, 5, 4, -128, 10, 9, 8, -128, 14, 13, 12, -128,
    );
    let alpha = _mm256_set1_epi32(0xFF00_0000u32 as i32);
    let mask128 = _mm_setr_epi8(2, 1, 0, -128, 6, 5, 4, -128, 10, 9, 8, -128, 14, 13, 12, -128);
    let alpha128 = _mm_set1_epi32(0xFF00_0000u32 as i32);
    let mut streamed = false;
    for sy in 0..h {
        let y = h - 1 - sy;
        let s = src.add(sy * stride);
        let d = dst.add(y * stride);
        let mis = (d as usize + stride) & 31;
        let stream = (mis == 0 || mis == 16) && w >= 4;
        let mut x = 0usize;
        if stream && mis == 16 {
            // top 4 source pixels -> last 16 bytes of the row (unaligned)
            let v = _mm_loadu_si128(s as *const __m128i);
            let v = if noswap {
                v
            } else {
                _mm_or_si128(_mm_shuffle_epi8(v, mask128), alpha128)
            };
            _mm_storeu_si128(
                d.add(stride - 16) as *mut __m128i,
                _mm_shuffle_epi32::<0x1B>(v),
            );
            x = 4;
        }
        let chunks = (w - x) / 8;
        for c in 0..chunks {
            let sx = x + c * 8;
            let mut v = _mm256_loadu_si256(s.add(sx * 4) as *const __m256i);
            if !noswap {
                v = _mm256_or_si256(_mm256_shuffle_epi8(v, mask), alpha);
            }
            let rev = _mm256_permutevar8x32_epi32(v, idx);
            let dd = d.add((w - 8 - sx) * 4) as *mut __m256i;
            if stream {
                _mm256_stream_si256(dd, rev);
            } else {
                _mm256_storeu_si256(dd, rev);
            }
        }
        for sx in (x + chunks * 8)..w {
            let v = *(s as *const u32).add(sx);
            let out = if noswap {
                v
            } else {
                ((v & 0xFF) << 16) | (v & 0xFF00) | ((v >> 16) & 0xFF) | 0xFF00_0000
            };
            *(d as *mut u32).add(w - 1 - sx) = out;
        }
        if stream {
            streamed = true;
        }
    }
    if streamed {
        _mm_sfence();
    }
}

impl Drop for RasterRunner {
    fn drop(&mut self) {
        // Tear down in dependency order. Handles are zero until their
        // create succeeds (`build_target` runs after the struct
        // exists), and destroying a zero/VK_NULL handle segfaults the
        // loader — so every destroy is guarded. A runner that failed
        // halfway through `new` drops zeros for everything not yet
        // created; the device/instance are destroyed only when the
        // device was actually created.
        // GfxFns is Copy: a copy keeps `self` free for the &mut helpers below.
        let f = self.gf;
        let dev = self.od.dev;
        if dev.is_null() {
            return;
        }
        if let Some(p) = self.overlay_pipe.take() {
            self.destroy_pipe(p);
        }
        if let Some(p) = self.stage_pipe.take() {
            self.destroy_pipe(p);
        }
        if let Some(p) = self.flip_pipe.take() {
            self.destroy_pipe(p);
        }
        if let Some(p) = self.hud_pipe.take() {
            self.destroy_pipe(p);
        }
        if let Some(p) = self.hud_erase_pipe.take() {
            self.destroy_pipe(p);
        }
        if let Some(p) = self._hud_clear_pipe.take() {
            self.destroy_pipe(p);
        }
        if let Some(p) = self.hud_comp_pipe.take() {
            self.destroy_pipe(p);
        }
        while let Some(p) = self.retired_pipes.pop() {
            self.destroy_pipe(p);
        }
        if self.pending_fence != 0 {
            let _ = self.wait_pending_fence();
        }
        self.free_frame_bufs();
        if !self.frame_stage_map.is_null() {
            if let Some((_, mem)) = self.frame_stage {
                unsafe { (f.unmap_memory)(dev, mem) };
            }
            self.frame_stage_map = ptr::null_mut();
        }
        if let Some((buf, mem)) = self.frame_stage.take() {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            unsafe { (f.free_memory)(dev, mem, ptr::null()) };
        }
        if !self.present_stage_map.is_null() {
            if let Some((_, mem)) = self.present_stage {
                unsafe { (f.unmap_memory)(dev, mem) };
            }
            self.present_stage_map = ptr::null_mut();
        }
        if let Some((buf, mem)) = self.present_stage.take() {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            unsafe { (f.free_memory)(dev, mem, ptr::null()) };
        }
        if let Some((buf, mem, _)) = self.blocks_buf.take() {
            unsafe { (f.destroy_buffer)(dev, buf, ptr::null()) };
            unsafe { (f.free_memory)(dev, mem, ptr::null()) };
            self.blocks_map = ptr::null_mut();
        }
        if self.cmd_pool != 0 {
            unsafe { (f.destroy_command_pool)(dev, self.cmd_pool, ptr::null()) };
        }
        if self.framebuffer != 0 {
            unsafe { (f.destroy_framebuffer)(dev, self.framebuffer, ptr::null()) };
        }
        if self.flip_fb != 0 {
            unsafe { (f.destroy_framebuffer)(dev, self.flip_fb, ptr::null()) };
        }
        if self.flip_rp != 0 {
            unsafe { (f.destroy_render_pass)(dev, self.flip_rp, ptr::null()) };
        }
        if self.hud_fb != 0 {
            unsafe { (f.destroy_framebuffer)(dev, self.hud_fb, ptr::null()) };
        }
        if self.hud_rp != 0 {
            unsafe { (f.destroy_render_pass)(dev, self.hud_rp, ptr::null()) };
        }
        if let Some(fb) = self.load_fb.take() {
            if fb != 0 {
                unsafe { (f.destroy_framebuffer)(dev, fb, ptr::null()) };
            }
        }
        if let Some(rp) = self.load_rp.take() {
            if rp != 0 {
                unsafe { (f.destroy_render_pass)(dev, rp, ptr::null()) };
            }
        }
        if self.render_pass != 0 {
            unsafe { (f.destroy_render_pass)(dev, self.render_pass, ptr::null()) };
        }
        if self.sampler_linear != 0 {
            unsafe { (f.destroy_sampler)(dev, self.sampler_linear, ptr::null()) };
        }
        if self.sampler != 0 {
            unsafe { (f.destroy_sampler)(dev, self.sampler, ptr::null()) };
        }
        if self.color_view != 0 {
            unsafe { (f.destroy_image_view)(dev, self.color_view, ptr::null()) };
        }
        if self.depth_view != 0 {
            unsafe { (f.destroy_image_view)(dev, self.depth_view, ptr::null()) };
        }
        if self.flip_view != 0 {
            unsafe { (f.destroy_image_view)(dev, self.flip_view, ptr::null()) };
        }
        if self.hud_view != 0 {
            unsafe { (f.destroy_image_view)(dev, self.hud_view, ptr::null()) };
        }
        if self.color_img != 0 {
            unsafe { (f.destroy_image)(dev, self.color_img, ptr::null()) };
        }
        if self.depth_img != 0 {
            unsafe { (f.destroy_image)(dev, self.depth_img, ptr::null()) };
        }
        if self.flip_img != 0 {
            unsafe { (f.destroy_image)(dev, self.flip_img, ptr::null()) };
        }
        if self.hud_img != 0 {
            unsafe { (f.destroy_image)(dev, self.hud_img, ptr::null()) };
        }
        if self.color_mem != 0 {
            unsafe { (f.free_memory)(dev, self.color_mem, ptr::null()) };
        }
        if self.depth_mem != 0 {
            unsafe { (f.free_memory)(dev, self.depth_mem, ptr::null()) };
        }
        if self.flip_mem != 0 {
            unsafe { (f.free_memory)(dev, self.flip_mem, ptr::null()) };
        }
        if self.hud_mem != 0 {
            unsafe { (f.free_memory)(dev, self.hud_mem, ptr::null()) };
        }
        for (img, mem, view) in self.atlases.drain(..) {
            if view != 0 {
                unsafe { (f.destroy_image_view)(dev, view, ptr::null()) };
            }
            if img != 0 {
                unsafe { (f.destroy_image)(dev, img, ptr::null()) };
            }
            if mem != 0 {
                unsafe { (f.free_memory)(dev, mem, ptr::null()) };
            }
        }
        self.destroy_wsi();
        // Destroy the device + instance like the compute runner does
        // (`ComputeRunner::drop`): the loader (`od.vk`) dlcloses on its
        // own `Drop` after this, so device-then-instance-then-dlclose is
        // the correct order. An earlier revision skipped both to dodge
        // a lavapipe teardown fault and leaked the whole device per
        // runner; the fault was the pool/layout ordering above, now
        // fixed. If lavapipe ever regresses, it fails loud (segfault),
        // not as a silent per-runner device leak.
        unsafe { (f.destroy_device)(dev, ptr::null()) };
        let destroy: unsafe extern "C" fn(vkffi::VkInstance, *const c_void) -> () =
            vkffi::ifn(&self.od.vk, self.od.inst, "vkDestroyInstance");
        unsafe { destroy(self.od.inst, ptr::null()) };
    }
}

impl RasterRunner {
    pub fn wsi_active(&self) -> bool {
        self.wsi.is_some()
    }

    /// Try to initialize an X11 WSI swapchain on the existing Vulkan device.
    ///
    /// The surface and swapchain are created for the RUNNER's physical device
    /// (`self.od.phys`, the one its `VkDevice` was created from); present
    /// support is verified, never assumed, and a device that cannot present is
    /// a clean error rather than a silent swap to a different GPU. Requires the
    /// instance to have VK_KHR_surface + VK_KHR_xlib_surface and the device
    /// VK_KHR_swapchain (the `*_for_xlib_wsi` open path enables both).
    /// - resolves extension procs dynamically (null => clear diagnostic)
    /// - creates an Xlib surface
    /// - verifies the runner device's queue family supports present
    /// - creates a swapchain if the swapchain extension/device support exists
    /// On any failure it returns Err and leaves the offscreen path intact.
    pub fn init_wsi_xlib(&mut self, display: *mut c_void, window: u64) -> Result<(), String> {
        if self.wsi.is_some() {
            return Ok(());
        }
        if display.is_null() || window == 0 {
            return Err("init_wsi_xlib: null display or window".to_string());
        }
        unsafe { self.init_wsi_xlib_inner(display, window) }
    }

    unsafe fn init_wsi_xlib_inner(&mut self, display: *mut c_void, window: u64) -> Result<(), String> {
        // Resolve instance-level surface procs. If missing, vkffi likely did
        // not enable the required instance extensions.
        let create_xlib_surface: unsafe extern "C" fn(
            vkffi::VkInstance,
            *const VkXlibSurfaceCreateInfoKHR,
            *const c_void,
            *mut VkSurfaceKHR,
        ) -> VkResult = self.resolve_iproc("vkCreateXlibSurfaceKHR")?;
        let destroy_surface: unsafe extern "C" fn(vkffi::VkInstance, VkSurfaceKHR, *const c_void) =
            self.resolve_iproc("vkDestroySurfaceKHR")?;
        let get_surface_support: unsafe extern "C" fn(VkPhysicalDevice, u32, VkSurfaceKHR, *mut u32) -> VkResult =
            self.resolve_iproc("vkGetPhysicalDeviceSurfaceSupportKHR")?;
        let get_surface_caps: unsafe extern "C" fn(VkPhysicalDevice, VkSurfaceKHR, *mut VkSurfaceCapabilitiesKHR) -> VkResult =
            self.resolve_iproc("vkGetPhysicalDeviceSurfaceCapabilitiesKHR")?;
        let get_surface_formats: unsafe extern "C" fn(VkPhysicalDevice, VkSurfaceKHR, *mut u32, *mut VkSurfaceFormatKHR) -> VkResult =
            self.resolve_iproc("vkGetPhysicalDeviceSurfaceFormatsKHR")?;
        let get_surface_present_modes: unsafe extern "C" fn(VkPhysicalDevice, VkSurfaceKHR, *mut u32, *mut u32) -> VkResult =
            self.resolve_iproc("vkGetPhysicalDeviceSurfacePresentModesKHR")?;

        // Device-level swapchain procs. Missing => device not created with VK_KHR_swapchain.
        let create_swapchain: unsafe extern "C" fn(VkDevice, *const VkSwapchainCreateInfoKHR, *const c_void, *mut VkSwapchainKHR) -> VkResult =
            self.resolve_dproc("vkCreateSwapchainKHR")?;
        let destroy_swapchain: unsafe extern "C" fn(VkDevice, VkSwapchainKHR, *const c_void) =
            self.resolve_dproc("vkDestroySwapchainKHR")?;
        let get_swapchain_images: unsafe extern "C" fn(VkDevice, VkSwapchainKHR, *mut u32, *mut VkImage) -> VkResult =
            self.resolve_dproc("vkGetSwapchainImagesKHR")?;
        let acquire_next_image: unsafe extern "C" fn(VkDevice, VkSwapchainKHR, u64, u64, VkFence, *mut u32) -> VkResult =
            self.resolve_dproc("vkAcquireNextImageKHR")?;
        let queue_present: unsafe extern "C" fn(VkQueue, *const VkPresentInfoKHR) -> VkResult =
            self.resolve_dproc("vkQueuePresentKHR")?;

        let sci = VkXlibSurfaceCreateInfoKHR {
            s_type: 1000004000, // VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR
            p_next: ptr::null(),
            flags: 0,
            dpy: display,
            window,
        };
        let mut surface: VkSurfaceKHR = 0;
        let rc = create_xlib_surface(self.od.inst, &sci, ptr::null(), &mut surface);
        if rc != vkffi::VK_SUCCESS {
            return Err(format!(
                "vkCreateXlibSurfaceKHR failed rc={rc} (vkffi instance likely missing VK_KHR_surface/VK_KHR_xlib_surface extensions)"
            ));
        }

        // The swapchain must live on the SAME physical device the runner's
        // VkDevice was created from. The old code enumerated physical devices
        // here and picked a present-capable one independently, so the runner
        // could render on one GPU while the swapchain presented on another —
        // the rc=-4 (OUT_OF_DEVICE_MEMORY on submit) / rc=-3 (surface lost or
        // wrong-device present) mismatch. vkffi exposes the runner's physical
        // device on OpenDevice; use it and only VERIFY present support.
        let phys = self.od.phys;
        if let Err(e) = self.verify_present_support(get_surface_support, surface) {
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err(e);
        }
        {
            let devinfo = vkffi::device_summary();
            vkffi::device_log_line(
                "wsi",
                &format!(
                    "WSI surface on the runner physical device {} queue-family={} (same device the frames render on; no independent present-device pick)",
                    if devinfo.is_empty() { "<unknown>" } else { devinfo.as_str() },
                    self.od.family
                ),
            );
        }

        let mut caps: VkSurfaceCapabilitiesKHR = std::mem::zeroed();
        vk_ok("surface-caps", get_surface_caps(phys, surface, &mut caps))
            .map_err(|e| { destroy_surface(self.od.inst, surface, ptr::null()); e })?;

        // Pick format: prefer BGRA8 UNORM, then BGRA8 SRGB, then any BGRA8/RGBA8.
        let mut fmt_count: u32 = 0;
        vk_ok("surface-formats-count", get_surface_formats(phys, surface, &mut fmt_count, ptr::null_mut()))
            .map_err(|e| { destroy_surface(self.od.inst, surface, ptr::null()); e })?;
        if fmt_count == 0 {
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err("surface has no formats".to_string());
        }
        let mut formats = vec![VkSurfaceFormatKHR { format: 0, color_space: 0 }; fmt_count as usize];
        vk_ok("surface-formats", get_surface_formats(phys, surface, &mut fmt_count, formats.as_mut_ptr()))
            .map_err(|e| { destroy_surface(self.od.inst, surface, ptr::null()); e })?;
        let chosen_fmt = pick_wsi_format(&formats);

        // Pick present mode: MAILBOX if available else FIFO.
        let mut pm_count: u32 = 0;
        vk_ok("present-modes-count", get_surface_present_modes(phys, surface, &mut pm_count, ptr::null_mut()))
            .map_err(|e| { destroy_surface(self.od.inst, surface, ptr::null()); e })?;
        let mut modes = vec![0u32; pm_count as usize];
        if pm_count > 0 {
            vk_ok("present-modes", get_surface_present_modes(phys, surface, &mut pm_count, modes.as_mut_ptr()))
                .map_err(|e| { destroy_surface(self.od.inst, surface, ptr::null()); e })?;
        }
        // Prefer MAILBOX (no tearing, uncapped), then IMMEDIATE (uncapped,
        // may tear), then FIFO (vsynced). The nested compositor often only
        // advertises FIFO, but when a mode that is not vsync-blocking is
        // available the present thread must not be throttled by it.
        //
        // SH2_FB_WSI_PRESENT_MODE is honoured EXACTLY (0=IMMEDIATE,
        // 1=MAILBOX, 2=FIFO) whenever the surface advertises that mode; a
        // request for an unavailable mode falls back to the MAILBOX-first
        // default and says so. Before this, an unsupported request silently
        // became MAILBOX, so `SH2_FB_WSI_PRESENT_MODE=2` on an IMMEDIATE-only
        // surface and a request for 0 both reported the same mode and the
        // FIFO-vs-MAILBOX comparison measured nothing.
        let has = |m: u32| modes.iter().any(|&x| x == m);
        let default_mode = if has(1) { 1 } else if has(0) { 0 } else { 2 };
        let requested = std::env::var("SH2_FB_WSI_PRESENT_MODE")
            .ok()
            .and_then(|v| v.trim().parse::<u32>().ok())
            .filter(|m| *m <= 2);
        let present_mode = match requested {
            Some(m) if has(m) => m,
            Some(m) => {
                eprintln!(
                    "fb_draw: WSI present mode {m} requested but not supported (available {:?}); using {default_mode}",
                    modes
                );
                default_mode
            }
            None => default_mode,
        };
        {   // The one and only present-mode log line.
            let name = match present_mode {
                0 => "IMMEDIATE",
                1 => "MAILBOX",
                2 => "FIFO",
                _ => "UNKNOWN",
            };
            match requested {
                Some(_) => eprintln!(
                    "fb_draw: WSI present mode = {present_mode} ({name}) [SH2_FB_WSI_PRESENT_MODE; available {:?}]",
                    modes
                ),
                None => eprintln!(
                    "fb_draw: WSI present mode = {present_mode} ({name}) [MAILBOX-first default; available {:?}]",
                    modes
                ),
            }
        }

        // THE SWAPCHAIN IS THE RUNNER'S RENDER SIZE, not the surface's
        // current extent. The finalize present pipeline has a STATIC
        // viewport/scissor at the runner size and a 1:1 texelFetch — it
        // cannot scale — so a swapchain at the window extent draws only a
        // canvas-sized corner and leaves the rest unwritten (LOAD_DONT_CARE
        // => black). That is the blank window after a maximize. A differing
        // imageExtent is scaled by the presentation engine (legal per
        // VkSwapchainCreateInfoKHR::imageExtent).
        let extent = VkExtent2D {
            width: self.width.clamp(caps.min_image_extent.width, caps.max_image_extent.width),
            height: self.height.clamp(caps.min_image_extent.height, caps.max_image_extent.height),
        };
        if extent.width == 0 || extent.height == 0 {
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err("swapchain extent is zero".to_string());
        }
        if extent.width != self.width || extent.height != self.height {
            eprintln!(
                "fb_gpu: WSI swapchain clamped to {}x{} (runner {}x{})",
                extent.width, extent.height, self.width, self.height
            );
        }

        // Three images beyond the minimum (clamped to the surface's maximum):
        // a small pool makes vkAcquireNextImageKHR stall waiting for the
        // compositor to release the previous image, and the present path now
        // keeps up to two frames in flight (see the double-buffered present
        // command buffers), so the pool must be deeper than that.
        let mut image_count = caps.min_image_count.saturating_add(3);
        if caps.max_image_count > 0 && image_count > caps.max_image_count {
            image_count = caps.max_image_count;
        }
        let usage = if (caps.supported_usage_flags & USAGE_COLOR_ATTACH) != 0 {
            USAGE_COLOR_ATTACH
        } else {
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err("surface does not support color attachment usage".to_string());
        };
        let composite_alpha = if (caps.supported_composite_alpha & 1) != 0 { 1 } // OPAQUE
            else if (caps.supported_composite_alpha & 2) != 0 { 2 }
            else if (caps.supported_composite_alpha & 4) != 0 { 4 }
            else { 8 };

        let sci = VkSwapchainCreateInfoKHR {
            s_type: 1000001000, // VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR
            p_next: ptr::null(),
            flags: 0,
            surface,
            min_image_count: image_count,
            image_format: chosen_fmt.format,
            image_color_space: chosen_fmt.color_space,
            image_extent: extent,
            image_array_layers: 1,
            image_usage: usage,
            image_sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
            pre_transform: if (caps.supported_transforms & caps.current_transform) != 0 { caps.current_transform } else { 1 },
            composite_alpha,
            present_mode,
            clipped: 1,
            old_swapchain: 0,
        };
        let mut swapchain: VkSwapchainKHR = 0;
        let rc = create_swapchain(self.od.dev, &sci, ptr::null(), &mut swapchain);
        if rc != vkffi::VK_SUCCESS {
            let devinfo = vkffi::device_summary();
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err(format!(
                "vkCreateSwapchainKHR rc={rc} on runner device {} (family {}, {}x{}, format={}, mode={}, images={}); VK_KHR_swapchain WAS enabled, so rc=-3 INITIALIZATION_FAILED = the driver refuses THIS surface on this adapter (window output on another GPU?). Set SH2_FB_GPU_DEVICE=intel|nvidia|<vendor:device>|<name>",
                if devinfo.is_empty() { "<unknown>" } else { devinfo.as_str() },
                self.od.family,
                extent.width,
                extent.height,
                chosen_fmt.format,
                present_mode,
                image_count
            ));
        }

        let mut nimg: u32 = 0;
        let rc = get_swapchain_images(self.od.dev, swapchain, &mut nimg, ptr::null_mut());
        if rc != vkffi::VK_SUCCESS || nimg == 0 {
            destroy_swapchain(self.od.dev, swapchain, ptr::null());
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err(format!("vkGetSwapchainImagesKHR failed rc={rc} count={nimg}"));
        }
        let mut images = vec![0u64; nimg as usize];
        let rc = get_swapchain_images(self.od.dev, swapchain, &mut nimg, images.as_mut_ptr());
        if rc != vkffi::VK_SUCCESS {
            destroy_swapchain(self.od.dev, swapchain, ptr::null());
            destroy_surface(self.od.inst, surface, ptr::null());
            return Err(format!("vkGetSwapchainImagesKHR(2) failed rc={rc}"));
        }

        // Build views/renderpass/framebuffers for swapchain images.
        let mut views: Vec<VkImageView> = Vec::new();
        for &img in &images {
            match self.make_view(img, chosen_fmt.format, VIEW_TYPE_2D, ASPECT_COLOR, 1) {
                Ok(v) => views.push(v),
                Err(e) => {
                    for v in views { (self.gf.destroy_image_view)(self.dev(), v, ptr::null()); }
                    destroy_swapchain(self.od.dev, swapchain, ptr::null());
                    destroy_surface(self.od.inst, surface, ptr::null());
                    return Err(format!("swapchain view: {e}"));
                }
            }
        }

        let render_pass = match self.make_present_render_pass(chosen_fmt.format) {
            Ok(rp) => rp,
            Err(e) => {
                for v in &views { (self.gf.destroy_image_view)(self.dev(), *v, ptr::null()); }
                destroy_swapchain(self.od.dev, swapchain, ptr::null());
                destroy_surface(self.od.inst, surface, ptr::null());
                return Err(e);
            }
        };

        let mut framebuffers: Vec<VkFramebuffer> = Vec::new();
        for &view in &views {
            let atts = [view];
            let fbci = VkFramebufferCreateInfo {
                s_type: STYPE_FRAMEBUFFER_CREATE_INFO,
                p_next: ptr::null(),
                flags: 0,
                render_pass,
                attachment_count: 1,
                p_attachments: atts.as_ptr(),
                width: extent.width,
                height: extent.height,
                layers: 1,
            };
            let mut fb: VkFramebuffer = 0;
            let rc = (self.gf.create_framebuffer)(self.dev(), &fbci, ptr::null(), &mut fb);
            if rc != vkffi::VK_SUCCESS {
                for fb2 in framebuffers { (self.gf.destroy_framebuffer)(self.dev(), fb2, ptr::null()); }
                (self.gf.destroy_render_pass)(self.dev(), render_pass, ptr::null());
                for v in &views { (self.gf.destroy_image_view)(self.dev(), *v, ptr::null()); }
                destroy_swapchain(self.od.dev, swapchain, ptr::null());
                destroy_surface(self.od.inst, surface, ptr::null());
                return Err(format!("swapchain framebuffer: rc={rc}"));
            }
            framebuffers.push(fb);
        }

        // Present-side double buffering: two command buffers plus one
        // acquire/render-done semaphore pair and one fence per slot. Built
        // before the swapchain goes live; any failure unwinds everything
        // created so far (the swapchain is destroyed here, so the caller's
        // fallback path sees the same clean state as a failed acquire).
        let sync = match self.alloc_wsi_present_sync() {
            Ok(s) => s,
            Err(e) => {
                for fb2 in framebuffers { (self.gf.destroy_framebuffer)(self.dev(), fb2, ptr::null()); }
                (self.gf.destroy_render_pass)(self.dev(), render_pass, ptr::null());
                for v in &views { (self.gf.destroy_image_view)(self.dev(), *v, ptr::null()); }
                destroy_swapchain(self.od.dev, swapchain, ptr::null());
                destroy_surface(self.od.inst, surface, ptr::null());
                return Err(e);
            }
        };
        let (present_cmds, acq_sems, render_sems) = sync;

        self.wsi = Some(WsiSwapchain {
            display,
            window,
            surface,
            swapchain,
            _format: chosen_fmt.format,
            extent,
            _images: images,
            views,
            render_pass,
            framebuffers,
            present_pipe: None,
            present_pipe_noflip: None,
            present_cmds,
            present_fences: [0; 2],
            acq_sems,
            render_sems,
            slot: 0,
            destroy_surface,
            destroy_swapchain,
            acquire_next_image,
            queue_present,
        });
        // One log line for the whole life of this swapchain: the extent (the
        // runner render size, never the window size), the present mode that
        // was actually chosen, and the image count actually granted.
        eprintln!(
            "fb_draw: WSI swapchain active {}x{} fmt={} present_mode={} images={}",
            extent.width, extent.height, chosen_fmt.format, present_mode, nimg
        );
        Ok(())
    }

    /// Allocate the present path's double-buffered command buffers and
    /// per-slot semaphores. `present_cmds[i]`/`acq_sems[i]`/`render_sems[i]`
    /// belong to slot i; a submit on slot i waits `acq_sems[i]` and signals
    /// `render_sems[i]`, which vkQueuePresentKHR then waits.
    unsafe fn alloc_wsi_present_sync(
        &self,
    ) -> Result<([VkCommandBuffer; 2], [VkSemaphore; 2], [VkSemaphore; 2]), String> {
        let vk = &self.od.vk;
        let (inst, dev) = (self.od.inst, self.od.dev);
        let mut cmds: [VkCommandBuffer; 2] = [ptr::null_mut(); 2];
        let mut acq: [VkSemaphore; 2] = [0; 2];
        let mut ren: [VkSemaphore; 2] = [0; 2];
        let mut err: Option<String> = None;
        for i in 0..2 {
            match vkffi::create_semaphore(vk, inst, dev) {
                Ok(s) => acq[i] = s,
                Err(e) => { err = Some(e); break; }
            }
            match vkffi::create_semaphore(vk, inst, dev) {
                Ok(s) => ren[i] = s,
                Err(e) => { err = Some(e); break; }
            }
            // Command buffers come from the runner's pool (freed with it).
            let cai = vkffi::VkCmdAllocInfo {
                s_type: 40,
                p_next: ptr::null(),
                pool: self.cmd_pool,
                level: 0,
                count: 1,
            };
            let mut cmd: VkCommandBuffer = ptr::null_mut();
            if let Err(e) = vk_ok("alloc-present-cmd", (self.gf.allocate_command_buffers)(dev, &cai, &mut cmd)) {
                err = Some(e);
                break;
            }
            cmds[i] = cmd;
        }
        if let Some(e) = err {
            for s in acq { vkffi::destroy_semaphore(vk, inst, dev, s); }
            for s in ren { vkffi::destroy_semaphore(vk, inst, dev, s); }
            return Err(e);
        }
        Ok((cmds, acq, ren))
    }

    fn resolve_iproc<T: Copy>(&self, name: &str) -> Result<T, String> {
        let p = self.od.vk.iproc(self.od.inst, name);
        if p.is_null() {
            return Err(format!(
                "missing instance proc {name} (vkffi instance may lack WSI extensions; not modified per task)"
            ));
        }
        Ok(unsafe { std::mem::transmute_copy::<*mut c_void, T>(&p) })
    }

    fn resolve_dproc<T: Copy>(&self, name: &str) -> Result<T, String> {
        // Do NOT use vkffi::Vk::dproc here: it asserts on null, but missing
        // WSI extension procs must be a clean fallback diagnostic.
        let gdpa_p = self.od.vk.iproc(self.od.inst, "vkGetDeviceProcAddr");
        if gdpa_p.is_null() {
            return Err("vkGetDeviceProcAddr missing".to_string());
        }
        let gdpa: unsafe extern "C" fn(VkDevice, *const std::ffi::c_char) -> *mut c_void =
            unsafe { std::mem::transmute(gdpa_p) };
        let cname = std::ffi::CString::new(name).unwrap();
        let mut p = unsafe { gdpa(self.od.dev, cname.as_ptr()) };
        if p.is_null() {
            p = self.od.vk.proc(name);
        }
        if p.is_null() {
            return Err(format!(
                "missing device proc {name} (vkffi device may lack VK_KHR_swapchain; not modified per task)"
            ));
        }
        Ok(unsafe { std::mem::transmute_copy::<*mut c_void, T>(&p) })
    }

    /// Verify that the runner's physical device and queue family can present to
    /// `surface`. This deliberately does NOT enumerate physical devices or
    /// choose one: the swapchain has to live on the device the runner's
    /// `VkDevice` was created from, or every acquire/submit/present against it
    /// is a cross-device mismatch (rc=-4 on submit, rc=-3 on present). When the
    /// selected device cannot present, say so precisely and leave the caller to
    /// re-select with `SH2_FB_GPU_DEVICE` rather than silently moving the
    /// swapchain to a device the frames are not rendered on.
    unsafe fn verify_present_support(
        &self,
        get_surface_support: unsafe extern "C" fn(vkffi::VkPhysicalDevice, u32, VkSurfaceKHR, *mut u32) -> VkResult,
        surface: VkSurfaceKHR,
    ) -> Result<(), String> {
        let mut supported: u32 = 0;
        let rc = get_surface_support(self.od.phys, self.od.family, surface, &mut supported);
        if rc != vkffi::VK_SUCCESS {
            return Err(format!(
                "WSI refused: vkGetPhysicalDeviceSurfaceSupportKHR for the runner's device (queue family {}) failed rc={rc}; the swapchain must use the device the runner renders on",
                self.od.family
            ));
        }
        if supported == 0 {
            let devinfo = vkffi::device_summary();
            return Err(format!(
                "WSI refused: runner device {} does not support present on this window's surface (queue family {}). Re-select the GPU with SH2_FB_GPU_DEVICE=intel|nvidia|<vendor:device>|<name>; the swapchain is NOT moved to a different device, because that is the rc=-4/rc=-3 mismatch",
                if devinfo.is_empty() { "<unknown>" } else { devinfo.as_str() },
                self.od.family
            ));
        }
        Ok(())
    }

    fn make_present_render_pass(&self, format: u32) -> Result<VkRenderPass, String> {
        let f = &self.gf;
        let dev = self.dev();
        let att = VkAttachmentDesc {
            flags: 0,
            format,
            samples: 1,
            load_op: LOAD_DONT_CARE,
            store_op: STORE_STORE,
            stencil_load_op: LOAD_DONT_CARE,
            stencil_store_op: STORE_DONT_CARE,
            initial_layout: LAYOUT_UNDEFINED,
            final_layout: 1000001002, // VK_IMAGE_LAYOUT_PRESENT_SRC_KHR
        };
        let color_ref = VkAttachmentRef {
            attachment: 0,
            layout: LAYOUT_COLOR_OPTIMAL,
        };
        let subpass = VkSubpassDesc {
            flags: 0,
            pipeline_bind_point: BIND_GRAPHICS,
            input_attachment_count: 0,
            p_input_attachments: ptr::null(),
            color_attachment_count: 1,
            p_color_attachments: &color_ref,
            p_resolve_attachments: ptr::null(),
            p_depth_stencil_attachment: ptr::null(),
            preserve_attachment_count: 0,
            p_preserve_attachments: ptr::null(),
        };
        let dep = VkSubpassDep {
            src_subpass: SUBPASS_EXTERNAL as u32,
            dst_subpass: 0,
            src_stage_mask: STAGE_COLOR_OUTPUT,
            dst_stage_mask: STAGE_COLOR_OUTPUT,
            src_access_mask: 0,
            dst_access_mask: ACCESS_COLOR_WRITE,
            dependency_flags: 0,
        };
        let rpci = VkRenderPassCreateInfo {
            s_type: STYPE_RENDER_PASS_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            attachment_count: 1,
            p_attachments: &att,
            subpass_count: 1,
            p_subpasses: &subpass,
            dependency_count: 1,
            p_dependencies: &dep,
        };
        let mut rp: VkRenderPass = 0;
        vk_ok("create-present-render-pass", unsafe {
            (f.create_render_pass)(dev, &rpci, ptr::null(), &mut rp)
        })?;
        Ok(rp)
    }

    /// Present the rendered frame via WSI swapchain.
    /// If a frame is open, it is finalized into the acquired swapchain image and
    /// submitted, then presented. Falls back to error if WSI is not active.
    pub fn present_wsi(&mut self) -> Result<(), String> {
        self.close_world_rp();
        // Consume the orientation hint before any early return so a failed
        // present does not leak fb0-orientation mode into the next frame.
        let noflip = self.wsi_src_fb0;
        self.wsi_src_fb0 = false;
        if self.wsi.is_none() {
            return Err("WSI not active (set SH2_FB_WSI=1 and call bash_o4_fb_gpu_set_wsi_window)".to_string());
        }
        // Pipelined: no CPU wait for the previous frame's fence here. The
        // swapchain acquire hands the image over with a SEMAPHORE, the
        // submit that renders into it waits that semaphore, signals a
        // render-done semaphore, and vkQueuePresentKHR waits that — so the
        // CPU never blocks for the GPU on the present path.
        while let Some(p) = self.retired_pipes.pop() {
            self.destroy_pipe(p);
        }

        // Slot rotation: the present pass alternates between two command
        // buffers, so the buffer being reset for THIS present is not the one
        // the previous present submit is still executing.
        let slot;
        let (swapchain, acquire_next_image, queue_present, rp, extent, fb_count,
             acq_sem, render_sem, present_cmd, prev_fence) = {
            let w = self.wsi.as_ref().unwrap();
            slot = w.slot ^ 1;
            (
                w.swapchain, w.acquire_next_image, w.queue_present, w.render_pass,
                w.extent, w.framebuffers.len(),
                w.acq_sems[slot], w.render_sems[slot], w.present_cmds[slot],
                w.present_fences[slot],
            )
        };
        if fb_count == 0 {
            return Err("WSI swapchain has no framebuffers".to_string());
        }

        // Reuse guard for this slot ONLY: its own submit is two presents old
        // and is normally finished already, so this is a collection, not a
        // stall. It also guarantees `acq_sem`/`render_sem` are unsignalled and
        // `present_cmd` is free before vkAcquireNextImageKHR signals the
        // semaphore and the buffer is reset.
        if prev_fence != 0 {
            let _ = unsafe { (self.gf.wait_for_fences)(self.dev(), 1, &prev_fence, 1, u64::MAX) };
            unsafe { (self.gf.destroy_fence)(self.dev(), prev_fence, ptr::null()) };
            self.wsi.as_mut().unwrap().present_fences[slot] = 0;
        }

        // Acquire: semaphore, no fence, no CPU wait.
        let mut image_index: u32 = 0;
        let rc = unsafe { acquire_next_image(self.dev(), swapchain, u64::MAX, acq_sem, 0, &mut image_index) };
        if rc == -1000001004 /* VK_ERROR_OUT_OF_DATE_KHR */ {
            let (disp, win) = if let Some(w) = self.wsi.as_ref() {
                (w.display, w.window)
            } else {
                (std::ptr::null_mut(), 0u64)
            };
            self.destroy_wsi();
            if !disp.is_null() && win != 0 {
                let _ = unsafe { self.init_wsi_xlib_inner(disp, win) };
            }
            // Skip this frame; next frame presents with the new swapchain.
            return Ok(());
        }
        if rc != vkffi::VK_SUCCESS && rc != 1000001003 /* SUBOPTIMAL_KHR */ {
            return Err(format!("vkAcquireNextImageKHR failed rc={rc}"));
        }
        let idx = image_index as usize;
        if idx >= fb_count {
            // Unreachable unless the driver misbehaves. Retire the swapchain
            // instead of continuing: the acquire already SIGNALLED this
            // slot's semaphore and nothing will wait it, and a swapchain
            // whose image indices do not fit its framebuffers cannot be
            // presented anyway.
            self.destroy_wsi();
            return Err(format!("swapchain image index {idx} out of range {fb_count}"));
        }

        // Prepare present pipeline (samples color_img into swapchain framebuffer).
        // CPU-uploaded S_px is already in fb0 orientation; GPU-rendered color_img
        // is in GPU orientation and needs the 180-degree finalize flip.
        let need_pipe = if noflip {
            self.wsi.as_ref().unwrap().present_pipe_noflip.is_none()
        } else {
            self.wsi.as_ref().unwrap().present_pipe.is_none()
        };
        if need_pipe {
            let frag: &[u8] = if noflip { FINALIZE_NOFLIP_FRAG } else { FINALIZE_FRAG };
            let pipe = self.compile_pipe_rp_geom(FINALIZE_VERT, None, frag, 2, false, rp)?;
            let info = VkDescriptorImageInfo {
                sampler: self.sampler,
                image_view: self.color_view,
                image_layout: LAYOUT_READ_ONLY,
            };
            let wr = vkffi::VkWriteSet {
                s_type: 35,
                p_next: ptr::null(),
                dst_set: pipe.set,
                dst_binding: 1,
                dst_array_element: 0,
                descriptor_count: 1,
                descriptor_type: DESC_COMBINED_SAMPLER,
                p_image_info: &info as *const VkDescriptorImageInfo as *const c_void,
                p_buffer_info: ptr::null(),
                p_texel_view: ptr::null(),
            };
            unsafe { (self.gf.update_descriptor_sets)(self.dev(), 1, &wr, 0, ptr::null()) };
            let w = self.wsi.as_mut().unwrap();
            if noflip { w.present_pipe_noflip = Some(pipe); } else { w.present_pipe = Some(pipe); }
        }

        let f = self.gf;
        // Which command buffer carries the present pass?
        //  - a frame is still open: its records (world, HUD, upload) already
        //    live in `self.cmd`, so the present pass must join them and be
        //    submitted together; `self.cmd` is not in flight (a frame is
        //    never opened on a buffer whose submit is still executing);
        //  - no frame open: record into this slot's own present command
        //    buffer, so no `self.cmd` in-flight fence wait is needed at all.
        let own_cmd = !self.frame_open;
        let cmd = if own_cmd {
            vk_ok("wsi-reset-cmd", unsafe { (f.reset_command_buffer)(present_cmd, 0) })?;
            let bi = vkffi::VkCmdBeginInfo {
                s_type: 42,
                p_next: ptr::null(),
                flags: CMD_ONE_TIME,
                p_inheritance_info: ptr::null(),
            };
            vk_ok("wsi-begin-cmd", unsafe { (f.begin_command_buffer)(present_cmd, &bi) })?;
            present_cmd
        } else {
            self.cmd
        };

        // Any HUD records recorded this frame must reach the colour image
        // before it is sampled by the present pass. (Normally the runtime
        // has already closed the frame via end_frame_submit; this covers a
        // direct present with the frame still open.) Only meaningful while a
        // frame is open: its records are in `cmd`.
        if !own_cmd {
            self.flush_hud_composite()?;
        }

        // Transition color_img for shader read.
        let range = VkImageSubRange {
            aspect_mask: ASPECT_COLOR,
            base_mip_level: 0,
            level_count: 1,
            base_array_layer: 0,
            layer_count: 1,
        };
        let to_read = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_COLOR_WRITE,
            dst_access_mask: ACCESS_SHADER_READ,
            old_layout: LAYOUT_COLOR_OPTIMAL,
            new_layout: LAYOUT_READ_ONLY,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: self.color_img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(cmd, STAGE_COLOR_OUTPUT, STAGE_FRAG_SHADER, 0, 0,
                ptr::null(), 0, ptr::null(), 1, &to_read);
        }

        let fb = self.wsi.as_ref().unwrap().framebuffers[idx];
        let pipe = {
            let w = self.wsi.as_ref().unwrap();
            if noflip { w.present_pipe_noflip.as_ref().unwrap() } else { w.present_pipe.as_ref().unwrap() }
        };
        let rpbi = VkRenderPassBeginInfo {
            s_type: STYPE_RENDER_PASS_BEGIN_INFO,
            p_next: ptr::null(),
            render_pass: rp,
            framebuffer: fb,
            render_area: VkRect2D {
                offset: VkOffset2D { x: 0, y: 0 },
                extent,
            },
            clear_value_count: 0,
            p_clear_values: ptr::null(),
        };
        unsafe { (f.cmd_begin_render_pass)(cmd, &rpbi, CONTENTS_INLINE) };
        unsafe {
            (f.cmd_bind_pipeline)(cmd, BIND_GRAPHICS, pipe.pipeline);
            (f.cmd_bind_descriptor_sets)(cmd, BIND_GRAPHICS, pipe.pipe_layout, 0, 1, &pipe.set, 0, ptr::null());
            (f.cmd_draw)(cmd, 3, 1, 0, 0);
            (f.cmd_end_render_pass)(cmd);
        }

        let back = VkImageBarrier {
            s_type: STYPE_IMAGE_BARRIER,
            p_next: ptr::null(),
            src_access_mask: ACCESS_SHADER_READ,
            dst_access_mask: ACCESS_COLOR_WRITE,
            old_layout: LAYOUT_READ_ONLY,
            new_layout: LAYOUT_COLOR_OPTIMAL,
            src_queue_family_index: u32::MAX,
            dst_queue_family_index: u32::MAX,
            image: self.color_img,
            subresource_range: range,
        };
        unsafe {
            (f.cmd_pipeline_barrier)(cmd, STAGE_FRAG_SHADER, STAGE_COLOR_OUTPUT, 0, 0,
                ptr::null(), 0, ptr::null(), 1, &back);
        }

        vk_ok("wsi-end-cmd", unsafe { (f.end_command_buffer)(cmd) })?;
        // The submit is the frame's (or the present-only) "frame submit": it
        // WAITS the acquire semaphore at COLOR_ATTACHMENT_OUTPUT (the first
        // point the swapchain image is written) and SIGNALS the render-done
        // semaphore that vkQueuePresentKHR waits. No CPU wait anywhere: the
        // fence is only collected when this slot's command buffer is reused.
        let wait_mask: u32 = STAGE_COLOR_OUTPUT;
        if own_cmd {
            let fci = vkffi::VkFenceCreateInfo { s_type: 8, p_next: ptr::null(), flags: 0 };
            let mut fence: VkFence = 0;
            vk_ok("wsi-present-fence", unsafe {
                (f.create_fence)(self.dev(), &fci, ptr::null(), &mut fence)
            })?;
            let si = vkffi::VkSubmitInfo {
                s_type: 4,
                p_next: ptr::null(),
                wait_count: 1,
                p_wait_sems: &acq_sem as *const VkSemaphore as *const c_void,
                p_wait_masks: &wait_mask,
                cmd_count: 1,
                p_cmds: &cmd,
                signal_count: 1,
                p_signal_sems: &render_sem as *const VkSemaphore as *const c_void,
            };
            let sr = vk_ok("wsi-submit", unsafe {
                (f.queue_submit)(self.od.queue, 1, &si, fence)
            });
            if let Err(e) = sr {
                unsafe { (f.destroy_fence)(self.dev(), fence, ptr::null()) };
                return Err(e);
            }
            self.wsi.as_mut().unwrap().present_fences[slot] = fence;
            self.frame_submits += 1;
        } else {
            self.frame_open = false;
            // `submit_cmd_async_sems` counts the submit itself.
            self.submit_cmd_async_sems(acq_sem, render_sem)?;
        }
        self.wsi.as_mut().unwrap().slot = slot;
        // Do NOT wait for the fence here: vkQueuePresentKHR is queued after
        // this submit on the same queue and waits `render_sem`, so the
        // presentation engine sees the rendered image. Waiting serialised
        // the CPU behind the render (measured swap ~88 ms/frame at 4K).

        let sc = self.wsi.as_ref().unwrap().swapchain;
        let present_info = VkPresentInfoKHR {
            s_type: 1000001001, // VK_STRUCTURE_TYPE_PRESENT_INFO_KHR
            p_next: ptr::null(),
            wait_semaphore_count: 1,
            p_wait_semaphores: &render_sem as *const VkSemaphore,
            swapchain_count: 1,
            p_swapchains: &sc,
            p_image_indices: &image_index,
            p_results: ptr::null_mut(),
        };
        let rc = unsafe { queue_present(self.od.queue, &present_info) };
        if rc != vkffi::VK_SUCCESS && rc != 1000001003 /* SUBOPTIMAL_KHR */ {
            return Err(format!("vkQueuePresentKHR failed rc={rc}"));
        }
        Ok(())
    }

    fn destroy_wsi(&mut self) {
        let Some(mut wsi) = self.wsi.take() else { return; };
        let dev = self.dev();
        let f = self.gf;
        // Ensure GPU is idle before destroying swapchain resources.
        if self.pending_fence != 0 {
            let _ = self.wait_pending_fence();
        }
        // Present-side sync: a slot fence may still be pending; the
        // semaphores must not be destroyed while a submit could signal or
        // wait them.
        for i in 0..2 {
            let fence = wsi.present_fences[i];
            if fence != 0 {
                let _ = unsafe { (f.wait_for_fences)(dev, 1, &fence, 1, u64::MAX) };
                unsafe { (f.destroy_fence)(dev, fence, ptr::null()) };
                wsi.present_fences[i] = 0;
            }
            vkffi::destroy_semaphore(&self.od.vk, self.od.inst, dev, wsi.acq_sems[i]);
            vkffi::destroy_semaphore(&self.od.vk, self.od.inst, dev, wsi.render_sems[i]);
            wsi.acq_sems[i] = 0;
            wsi.render_sems[i] = 0;
            // The present command buffers are pool-owned: they are freed with
            // `cmd_pool` in Drop, which runs after this.
            wsi.present_cmds[i] = ptr::null_mut();
        }
        if let Some(pipe) = wsi.present_pipe.take() {
            self.destroy_pipe(pipe);
        }
        if let Some(pipe) = wsi.present_pipe_noflip.take() {
            self.destroy_pipe(pipe);
        }
        for fb in wsi.framebuffers.drain(..) {
            if fb != 0 {
                unsafe { (f.destroy_framebuffer)(dev, fb, ptr::null()) };
            }
        }
        if wsi.render_pass != 0 {
            unsafe { (f.destroy_render_pass)(dev, wsi.render_pass, ptr::null()) };
        }
        for v in wsi.views.drain(..) {
            if v != 0 {
                unsafe { (f.destroy_image_view)(dev, v, ptr::null()) };
            }
        }
        // swapchain images are owned by the swapchain
        if wsi.swapchain != 0 {
            unsafe { (wsi.destroy_swapchain)(dev, wsi.swapchain, ptr::null()) };
        }
        if wsi.surface != 0 {
            unsafe { (wsi.destroy_surface)(self.od.inst, wsi.surface, ptr::null()) };
        }
    }
}

fn pick_wsi_format(formats: &[VkSurfaceFormatKHR]) -> VkSurfaceFormatKHR {
    // Prefer BGRA8 UNORM/SRGB as requested.
    let prefs: [(u32, u32); 4] = [
        (44, 0), // B8G8R8A8_UNORM, SRGB_NONLINEAR
        (50, 0), // B8G8R8A8_SRGB
        (37, 0), // R8G8B8A8_UNORM
        (43, 0), // R8G8B8A8_SRGB
    ];
    for (fmt, cs) in prefs {
        if let Some(f) = formats.iter().copied().find(|f| f.format == fmt && f.color_space == cs) {
            return f;
        }
    }
    // Any BGRA8
    if let Some(f) = formats.iter().copied().find(|f| f.format == 44 || f.format == 50) {
        return f;
    }
    formats[0]
}

// ---- layout tests -----------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    /// FFI layout contract for the graphics subset: struct sizes must
    /// equal the C ABI (`vulkan_core.h`, `/tmp/vk_abi.txt` from gcc
    /// `sizeof`). Same rule as the compute runner: a wrong size
    /// smashes the stack across the call boundary.
    #[test]
    fn gfx_struct_layouts_match_c_abi() {
        assert_eq!(std::mem::size_of::<VkImageCreateInfo>(), 88);
        assert_eq!(std::mem::size_of::<VkImageViewCreateInfo>(), 80);
        assert_eq!(std::mem::size_of::<VkSamplerCreateInfo>(), 80);
        assert_eq!(std::mem::size_of::<VkAttachmentDesc>(), 36);
        assert_eq!(std::mem::size_of::<VkRenderPassCreateInfo>(), 64);
        assert_eq!(std::mem::size_of::<VkFramebufferCreateInfo>(), 64);
        assert_eq!(std::mem::size_of::<VkVertexInputCreateInfo>(), 48);
        assert_eq!(std::mem::size_of::<VkInputAssemblyCreateInfo>(), 32);
        assert_eq!(std::mem::size_of::<VkViewportCreateInfo>(), 48);
        assert_eq!(std::mem::size_of::<VkRasterCreateInfo>(), 64);
        assert_eq!(std::mem::size_of::<VkMultisampleCreateInfo>(), 48);
        assert_eq!(std::mem::size_of::<VkDepthStencilCreateInfo>(), 104);
        assert_eq!(std::mem::size_of::<VkBlendAttachment>(), 32);
        assert_eq!(std::mem::size_of::<VkColorBlendCreateInfo>(), 56);
        assert_eq!(std::mem::size_of::<VkPushRange>(), 12);
        assert_eq!(std::mem::size_of::<VkStageInfo>(), 48);
        assert_eq!(std::mem::size_of::<VkGraphicsPipelineCreateInfo>(), 144);
        assert_eq!(std::mem::size_of::<VkRenderPassBeginInfo>(), 64);
        assert_eq!(std::mem::size_of::<VkClearValue>(), 16);
        assert_eq!(std::mem::size_of::<VkImageBarrier>(), 72);
        assert_eq!(std::mem::size_of::<VkBufferImageCopy>(), 56);
        assert_eq!(std::mem::size_of::<VkDescriptorImageInfo>(), 24);
        assert_eq!(std::mem::size_of::<PushConstants>(), 48);
    }

    /// The WSI present path's sync contract, exercised without a surface:
    /// a queue submit that SIGNALS a binary semaphore, then a second submit
    /// that WAITS it (and signals another). That is the
    /// acquire → render → present handoff with the swapchain removed, so it
    /// validates vkCreateSemaphore/vkDestroySemaphore and the
    /// VkSubmitInfo wait/signal fields end to end on whatever device is
    /// present (lavapipe included).
    #[test]
    fn submit_semaphore_handoff() {
        let mut r = match RasterRunner::new(16, 16) {
            Ok(r) => r,
            Err(e) => {
                eprintln!("SKIP submit_semaphore_handoff: {e}");
                return;
            }
        };
        let (inst, dev) = (r.od.inst, r.od.dev);
        let sem_a = vkffi::create_semaphore(&r.od.vk, inst, dev).expect("create semaphore A");
        let sem_b = vkffi::create_semaphore(&r.od.vk, inst, dev).expect("create semaphore B");
        assert_ne!(sem_a, 0, "null semaphore A");
        assert_ne!(sem_b, 0, "null semaphore B");
        let f = r.gf;
        let begin = |r: &mut RasterRunner, f: &GfxFns| {
            let bi = vkffi::VkCmdBeginInfo {
                s_type: 42,
                p_next: ptr::null(),
                flags: CMD_ONE_TIME,
                p_inheritance_info: ptr::null(),
            };
            vk_ok("test-begin", unsafe { (f.begin_command_buffer)(r.cmd, &bi) }).expect("begin cmd");
        };

        // Submit 1: an empty recording that signals A.
        r.begin_frame().expect("begin_frame");
        vk_ok("test-end", unsafe { (f.end_command_buffer)(r.cmd) }).expect("end cmd");
        r.frame_open = false;
        r.submit_cmd_async_sems(0, sem_a).expect("submit signal A");
        r.wait_pending_fence().expect("fence after signal A");

        // Submit 2: waits A (signalled above) and signals B.
        vk_ok("test-reset", unsafe { (f.reset_command_buffer)(r.cmd, 0) }).expect("reset cmd");
        begin(&mut r, &f);
        vk_ok("test-end", unsafe { (f.end_command_buffer)(r.cmd) }).expect("end cmd");
        r.submit_cmd_async_sems(sem_a, sem_b).expect("submit wait A signal B");
        r.wait_pending_fence().expect("fence after the semaphore chain");

        vkffi::destroy_semaphore(&r.od.vk, inst, dev, sem_a);
        vkffi::destroy_semaphore(&r.od.vk, inst, dev, sem_b);
    }

    /// Probe: draw overlay records into the HUD layer and composite them
    /// over a cleared world. Reproduces the GPU-HUD path without the game.
    #[test]
    fn hud_layer_probe() {
        let Some(_) = std::env::var_os("SH2_FB_HUD_PROBE") else {
            eprintln!("SKIP hud_layer_probe (set SH2_FB_HUD_PROBE=1)");
            return;
        };
        if !vkffi::has_compute_device() {
            eprintln!("SKIP hud_layer_probe: no Vulkan device");
            return;
        }
        let mut r = RasterRunner::new(64, 64).expect("runner");
        let atlas: Vec<u8> = vec![128u8; 4 * 4 * 4];
        let (_i, _m, view) = r.upload_atlas(&atlas, 4, 2).expect("atlas");
        let push = PushConstants { cam0: [0.0; 4], cam1: [0.0, 0.0, 64.0, 64.0], cfg: [0; 4] };
        // clear world to blue through the blocks-less clear path
        r.begin_frame().unwrap();
        r.draw_blocks(
            include_bytes!("fb_spv/blocks.vert.spv"),
            include_bytes!("fb_spv/blocks.frag.spv"),
            &[],
            &push,
            view,
        )
        .ok();
        // gold rect centre (0,0), half the screen, alpha .5
        let recs = vec![0.0f32, 0.0, 0.5, 0.5, 1.0, 0.85, 0.1, 0.5, 0.0, 0.0, 0.0, 0.0];
        r.draw_hud_overlay(
            include_bytes!("fb_spv/overlay.vert.spv"),
            include_bytes!("fb_spv/overlay.frag.spv"),
            &recs,
            64,
            64,
            view,
        )
        .unwrap();
        r.composite_hud(
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.vert.spv")),
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.frag.spv")),
        )
        .unwrap();
        // Second payload in the same frame (the game emits several): a small
        // opaque green rect. This MUST see the first pass's HUD contents plus
        // transition the HUD image back from READ_ONLY to COLOR_OPTIMAL.
        let recs2 = vec![-0.5f32, 0.0, 0.25, 0.25, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0];
        r.draw_hud_overlay(
            include_bytes!("fb_spv/overlay.vert.spv"),
            include_bytes!("fb_spv/overlay.frag.spv"),
            &recs2,
            64,
            64,
            view,
        )
        .unwrap();
        r.composite_hud(
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.vert.spv")),
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.frag.spv")),
        )
        .unwrap();
        // Erase (kind 3) the second rect before the (deferred) composite: it
        // must punch a hole in the HUD layer, showing the world underneath.
        let mut erase = recs2.clone();
        erase[9] = 3.0; // kind = erase
        r.draw_hud_overlay(
            include_bytes!("fb_spv/overlay.vert.spv"),
            include_bytes!("fb_spv/overlay.frag.spv"),
            &erase,
            64,
            64,
            view,
        )
        .unwrap();
        r.composite_hud(
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.vert.spv")),
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.frag.spv")),
        )
        .unwrap();
        let px = r.end_frame_readback().unwrap();
        let o = ((32 * 64) + 32) * 4;
        let centre = [px[o], px[o + 1], px[o + 2], px[o + 3]];
        eprintln!("hud probe centre pixel = {centre:?}");
        let o2 = ((4 * 64) + 4) * 4;
        eprintln!("hud probe corner pixel = {:?}", &px[o2..o2 + 4]);
        // second rect at (-0.5, 0) in a 64px view -> x≈16, y≈32
        let o3 = ((32 * 64) + 16) * 4;
        let second = [px[o3], px[o3 + 1], px[o3 + 2], px[o3 + 3]];
        eprintln!("hud probe second-rect pixel = {second:?}");
        // Premultiplied composite: gold (1,.85,.1) at alpha .5 over the black
        // world is (0.5,0.425,0.05) => BGRA memory [13,108,128,128]. The old
        // src-alpha composite double-multiplied alpha and gave ~[7,55,64].
        let close = |a: &[u8; 4], b: [i32; 4]| {
            (0..4).all(|i| (a[i] as i32 - b[i]).abs() <= 2)
        };
        assert!(close(&centre, [13, 108, 128, 128]), "centre {centre:?} != premultiplied gold");
        // The green rect was erased before compositing: the world (black)
        // shows through, not green.
        assert!(close(&second, [0, 0, 0, 0]), "second rect {second:?} was not erased");

        // Frame 2: a kind-4 C record clears the whole HUD layer.
        r.begin_frame().unwrap();
        // Paint the world black explicitly (draw_blocks refuses an empty
        // record list and does not clear), so a cleared HUD must leave black.
        let black_world = vec![0.0f32, 0.0, 2.0, 2.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0];
        r.draw_overlay(
            include_bytes!("fb_spv/overlay.vert.spv"),
            include_bytes!("fb_spv/overlay.frag.spv"),
            &black_world,
            &push,
            view,
        )
        .unwrap();
        r.draw_hud_overlay(
            include_bytes!("fb_spv/overlay.vert.spv"),
            include_bytes!("fb_spv/overlay.frag.spv"),
            &recs,
            64,
            64,
            view,
        )
        .unwrap();
        // kind 4 = clear the HUD layer (fullscreen quad)
        let clear = vec![0.0f32, 0.0, 2.0, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 4.0, 0.0, 0.0];
        r.draw_hud_overlay(
            include_bytes!("fb_spv/overlay.vert.spv"),
            include_bytes!("fb_spv/overlay.frag.spv"),
            &clear,
            64,
            64,
            view,
        )
        .unwrap();
        r.composite_hud(
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.vert.spv")),
            include_bytes!(concat!(env!("OUT_DIR"), "/composite.frag.spv")),
        )
        .unwrap();
        let px2 = r.end_frame_readback().unwrap();
        let cleared = [px2[o], px2[o + 1], px2[o + 2], px2[o + 3]];
        eprintln!("hud probe cleared centre pixel = {cleared:?}");
        assert!(close(&cleared, [0, 0, 0, 255]), "kind-4 clear left HUD pixels: {cleared:?}");
    }

    #[test]
    fn rgba8_to_bgrx_swaps_channels() {
        let rgba = [1u8, 2, 3, 4, 10, 20, 30, 40];
        let bgrx = RasterRunner::rgba8_to_bgrx(&rgba);
        assert_eq!(&bgrx, &[3, 2, 1, 255, 30, 20, 10, 255]);
    }

    /// The mirror/convert pass is the frame's CPU floor and feeds the frame
    /// capture, the fb0 parity contract and the HUD composite, so its output
    /// is a byte-for-byte contract, not an approximation. Pin it against a
    /// pixel-by-pixel reference at every geometry class the tuned kernels
    /// special-case: narrower than one vector (w < 8), widths that are not a
    /// multiple of 8 (scalar tail at the row start), odd strides (the row
    /// end's alignment alternates from row to row), and frames large enough
    /// for the non-temporal store path in BOTH channel orders. The
    /// destination is exercised at four alignments, because a calloc'd or
    /// malloc'd surface is 16-byte aligned and the streaming-store path needs
    /// a 32-byte aligned block.
    #[cfg(target_arch = "x86_64")]
    #[test]
    fn bgrx_mirror_convert_is_byte_exact() {
        if !std::arch::is_x86_feature_detected!("avx2") {
            eprintln!("skipped: no avx2");
            return; // the scalar fallback is the same code it always was
        }
        // (w, h, above the streaming-store size gate?)
        let cases = [
            (1usize, 1usize), (3, 2), (4, 1), (7, 5), (8, 8), (101, 43), (97, 3),
            (1600, 1200),   // 7.7 MB: streaming stores
            (1613, 1201),   // odd stride: row-end alignment alternates
        ];
        for (w, h) in cases {
            let n = w * h * 4;
            let mut src = vec![0u8; n];
            for (i, b) in src.iter_mut().enumerate() {
                *b = (i as u32).wrapping_mul(2654435761).wrapping_add(7) as u8;
            }
            // reference: dst px (x,y) = src px (w-1-x, h-1-y); RGBA -> BGRX
            // sets X to 255, the BGRA (noswap) path copies the dword as-is.
            let mut want_swap = vec![0u8; n];
            let mut want_noswap = vec![0u8; n];
            for y in 0..h {
                for x in 0..w {
                    let s = ((h - 1 - y) * w + (w - 1 - x)) * 4;
                    let d = (y * w + x) * 4;
                    want_swap[d] = src[s + 2];
                    want_swap[d + 1] = src[s + 1];
                    want_swap[d + 2] = src[s];
                    want_swap[d + 3] = 255;
                    want_noswap[d..d + 4].copy_from_slice(&src[s..s + 4]);
                }
            }
            for noswap in [true, false] {
                let want = if noswap { &want_noswap } else { &want_swap };
                let mut raw = vec![0u8; n + 128];
                let base = raw.as_ptr() as usize;
                for mis in [0usize, 8, 16, 24] {
                    let off = (32 - base % 32) % 32 + mis;
                    assert!(off + n <= raw.len());
                    for b in raw.iter_mut() {
                        *b = 0x5A;
                    }
                    unsafe {
                        let p = raw.as_mut_ptr().add(off);
                        copy_bgrx_mirrored_avx2(src.as_ptr(), p, w, h, noswap);
                        let got = std::slice::from_raw_parts(p, n);
                        assert!(
                            got == want.as_slice(),
                            "mirror/convert mismatch at {w}x{h} noswap={noswap} mis={mis}"
                        );
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod layout_tests {
    use super::*;

    /// Vulkan ABI evidence for the vertex-input path (sizes/offsets).
    /// Any mismatch here is our marshalling bug; all-clean shifts the
    /// question to the driver.
    #[test]
    fn vertex_input_struct_abi() {
        eprintln!(
            "binding: size={} binding@{} stride@{} rate@{}",
            std::mem::size_of::<VkVertexBindingDesc>(),
            std::mem::offset_of!(VkVertexBindingDesc, binding),
            std::mem::offset_of!(VkVertexBindingDesc, stride),
            std::mem::offset_of!(VkVertexBindingDesc, input_rate),
        );
        eprintln!(
            "attr: size={} loc@{} binding@{} format@{} offset@{}",
            std::mem::size_of::<VkVertexAttrDesc>(),
            std::mem::offset_of!(VkVertexAttrDesc, location),
            std::mem::offset_of!(VkVertexAttrDesc, binding),
            std::mem::offset_of!(VkVertexAttrDesc, format),
            std::mem::offset_of!(VkVertexAttrDesc, offset),
        );
        eprintln!(
            "vi: size={} sType@{} count@{} pBindings@{} attrCount@{} pAttrs@{}",
            std::mem::size_of::<VkVertexInputCreateInfo>(),
            std::mem::offset_of!(VkVertexInputCreateInfo, s_type),
            std::mem::offset_of!(VkVertexInputCreateInfo, binding_count),
            std::mem::offset_of!(VkVertexInputCreateInfo, p_bindings),
            std::mem::offset_of!(VkVertexInputCreateInfo, attribute_count),
            std::mem::offset_of!(VkVertexInputCreateInfo, p_attributes),
        );
        assert_eq!(std::mem::size_of::<VkVertexBindingDesc>(), 12);
        assert_eq!(std::mem::size_of::<VkVertexAttrDesc>(), 16);
        assert_eq!(std::mem::size_of::<VkVertexInputCreateInfo>(), 48);
        assert_eq!(std::mem::offset_of!(VkVertexInputCreateInfo, flags), 16);
        assert_eq!(std::mem::offset_of!(VkVertexInputCreateInfo, binding_count), 20);
        assert_eq!(std::mem::offset_of!(VkVertexInputCreateInfo, p_bindings), 24);
        assert_eq!(std::mem::offset_of!(VkVertexInputCreateInfo, attribute_count), 32);
        assert_eq!(std::mem::offset_of!(VkVertexInputCreateInfo, p_attributes), 40);
    }
}
