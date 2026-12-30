//! Minimal Vulkan FFI (docs/BASH-O4.md §4.4, M3 scaffolding).
//!
//! `libvulkan.so.1` is opened at RUNTIME (`dlopen` — never a build
//! dependency, so missing Vulkan never breaks the build). The
//! instance/device/compute subset is bound here, with layouts verified
//! against `vulkan_core.h`; the GRAPHICS subset (render pass +
//! framebuffer + graphics pipeline + image readback) lives in
//! `crate::fb_draw`, which reuses this module's loader + device open.
//! Used by `--check` (device presence) and the lavapipe end-to-end
//! dispatch tests; generated-code host-split wiring is M3-remaining.

use std::ffi::{c_char, c_int, c_void, CString};
use std::ptr;
use std::sync::Mutex;

// ---- loader -----------------------------------------------------------

const RTLD_NOW: c_int = 2;

extern "C" {
    fn dlopen(name: *const c_char, flags: c_int) -> *mut c_void;
    fn dlsym(handle: *mut c_void, sym: *const c_char) -> *mut c_void;
    fn dlclose(handle: *mut c_void) -> c_int;
}

fn lib_path() -> String {
    std::env::var("BASH_O4_VULKAN_LIB").unwrap_or_else(|_| "libvulkan.so.1".to_string())
}

// ---- handles ----------------------------------------------------------

pub(crate) type VkInstance = *mut c_void;
pub(crate) type VkPhysicalDevice = *mut c_void;
pub(crate) type VkDevice = *mut c_void;
pub(crate) type VkQueue = *mut c_void;
pub(crate) type VkBuffer = u64;
pub(crate) type VkDeviceMemory = u64;
pub(crate) type VkDescriptorSetLayout = u64;
pub(crate) type VkPipelineLayout = u64;
pub(crate) type VkShaderModule = u64;
pub(crate) type VkPipeline = u64;
pub(crate) type VkDescriptorPool = u64;
pub(crate) type VkDescriptorSet = u64;
pub(crate) type VkCommandPool = u64;
pub(crate) type VkCommandBuffer = *mut c_void;
pub(crate) type VkFence = u64;
/// Non-dispatchable handle (u64 on 64-bit Vulkan). Binary semaphores are how
/// a swapchain acquire hands the image to a queue submit without a CPU-side
/// fence wait (see `fb_draw::present_wsi`).
#[allow(dead_code)]
pub(crate) type VkSemaphore = u64;
pub(crate) type VkResult = i32;
pub(crate) const VK_SUCCESS: VkResult = 0;

// ---- WSI handles/constants (KHR surface + swapchain) ------------------
// Non-dispatchable handles are u64 on 64-bit Vulkan.
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) type VkSurfaceKHR = u64;
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) type VkSwapchainKHR = u64;
#[allow(dead_code)]
pub(crate) type VkImage = u64;

#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const STYPE_XLIB_SURFACE_CREATE_INFO_KHR: u32 = 1000004000;
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const STYPE_SWAPCHAIN_CREATE_INFO_KHR: u32 = 1000001000;
#[allow(dead_code)]
pub(crate) const STYPE_PRESENT_INFO_KHR: u32 = 1000001001;

#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const KHR_SURFACE_EXT: &[u8] = b"VK_KHR_surface\0";
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const KHR_XLIB_SURFACE_EXT: &[u8] = b"VK_KHR_xlib_surface\0";
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const KHR_SWAPCHAIN_EXT: &[u8] = b"VK_KHR_swapchain\0";

// Common values (vulkan_core.h)
#[allow(dead_code)]
pub(crate) const COLOR_SPACE_SRGB_NONLINEAR_KHR: u32 = 0;
#[allow(dead_code)]
pub(crate) const FORMAT_B8G8R8A8_UNORM: u32 = 44;
#[allow(dead_code)]
pub(crate) const PRESENT_MODE_FIFO_KHR: u32 = 2;
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const COMPOSITE_ALPHA_OPAQUE_BIT_KHR: u32 = 0x1;
#[allow(dead_code)]
#[allow(dead_code)]
pub(crate) const SURFACE_TRANSFORM_IDENTITY_BIT_KHR: u32 = 0x1;
#[allow(dead_code)]
pub(crate) const IMAGE_USAGE_COLOR_ATTACHMENT_BIT: u32 = 0x10;
#[allow(dead_code)]
pub(crate) const IMAGE_USAGE_TRANSFER_SRC_BIT: u32 = 0x1;

// ---- sType values (vulkan_core.h) -------------------------------------

const STYPE_APPLICATION_INFO: u32 = 0;
const STYPE_INSTANCE_CREATE_INFO: u32 = 1;
const STYPE_DEVICE_QUEUE_CREATE_INFO: u32 = 2;
const STYPE_DEVICE_CREATE_INFO: u32 = 3;
const STYPE_SUBMIT_INFO: u32 = 4;
const STYPE_MEMORY_ALLOCATE_INFO: u32 = 5;
const STYPE_FENCE_CREATE_INFO: u32 = 8;
#[allow(dead_code)]
pub(crate) const STYPE_SEMAPHORE_CREATE_INFO: u32 = 9;
const STYPE_BUFFER_CREATE_INFO: u32 = 12;
#[allow(dead_code)]
pub(crate) const STYPE_SHADER_MODULE_CREATE_INFO: u32 = 16;
const STYPE_COMPUTE_PIPELINE_CREATE_INFO: u32 = 29;
const STYPE_PIPELINE_LAYOUT_CREATE_INFO: u32 = 30;
const STYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO: u32 = 32;
const STYPE_DESCRIPTOR_POOL_CREATE_INFO: u32 = 33;
const STYPE_DESCRIPTOR_SET_ALLOCATE_INFO: u32 = 34;
const STYPE_WRITE_DESCRIPTOR_SET: u32 = 35;
const STYPE_COMMAND_POOL_CREATE_INFO: u32 = 39;
const STYPE_COMMAND_BUFFER_ALLOCATE_INFO: u32 = 40;
const STYPE_COMMAND_BUFFER_BEGIN_INFO: u32 = 42;

const QUEUE_COMPUTE_BIT: u32 = 0x2;
#[allow(dead_code)]
pub(crate) const QUEUE_GRAPHICS_BIT: u32 = 0x1;
const BUFFER_USAGE_STORAGE: u32 = 0x20;
const MEM_HOST_VISIBLE: u32 = 0x1;
const MEM_HOST_COHERENT: u32 = 0x2;
const DESC_STORAGE_BUFFER: u32 = 7;
const STAGE_COMPUTE: u32 = 0x20;
const BIND_COMPUTE: u32 = 1;
const SHARING_EXCLUSIVE: u32 = 0;
const CMD_LEVEL_PRIMARY: u32 = 0;
const API_VERSION_1_1: u32 = (1 << 22) | (1 << 12);

// ---- structs (C layout, verified against vulkan_core.h) ---------------

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkApplicationInfo {
    s_type: u32,
    p_next: *const c_void,
    p_app_name: *const c_char,
    app_version: u32,
    p_engine_name: *const c_char,
    engine_version: u32,
    api_version: u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkInstanceCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    p_app_info: *const VkApplicationInfo,
    enabled_layer_count: u32,
    pp_enabled_layer_names: *const *const c_char,
    enabled_extension_count: u32,
    pp_enabled_extension_names: *const *const c_char,
}

#[repr(C)]
#[derive(Clone, Copy)]
#[allow(dead_code)]
pub(crate) struct VkQueueFamilyProps {
    pub(crate) flags: u32,
    pub(crate) count: u32,
    _timestamp_bits: u32,
    _granularity: [u32; 3],
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkDeviceQueueCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    family_index: u32,
    queue_count: u32,
    p_priorities: *const f32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkDeviceCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    queue_create_info_count: u32,
    p_queue_create_infos: *const VkDeviceQueueCreateInfo,
    enabled_layer_count: u32,
    pp_enabled_layer_names: *const *const c_char,
    enabled_extension_count: u32,
    pp_enabled_extension_names: *const *const c_char,
    p_enabled_features: *const c_void,
}

#[repr(C)]
#[derive(Clone, Copy)]
#[allow(dead_code)]
pub(crate) struct VkMemoryType {
    pub(crate) property_flags: u32,
    pub(crate) heap_index: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
#[allow(dead_code)]
pub(crate) struct VkMemoryHeap {
    pub(crate) size: u64,
    pub(crate) flags: u32,
    _pad: u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkMemoryProps {
    pub(crate) type_count: u32,
    pub(crate) types: [VkMemoryType; 32],
    pub(crate) heap_count: u32,
    pub(crate) heaps: [VkMemoryHeap; 16],
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkBufferCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) size: u64,
    pub(crate) usage: u32,
    pub(crate) sharing_mode: u32,
    pub(crate) queue_family_index_count: u32,
    pub(crate) p_queue_family_indices: *const u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkMemoryReq {
    pub(crate) size: u64,
    pub(crate) alignment: u64,
    pub(crate) type_bits: u32,
    _pad: u32,
}

impl VkMemoryReq {
    pub(crate) fn zero() -> Self {
        VkMemoryReq {
            size: 0,
            alignment: 0,
            type_bits: 0,
            _pad: 0,
        }
    }
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkMemoryAllocInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) size: u64,
    pub(crate) type_index: u32,
    _pad: u32,
}

impl VkMemoryAllocInfo {
    pub(crate) fn for_type(s_type: u32, size: u64, type_index: u32) -> Self {
        VkMemoryAllocInfo {
            s_type,
            p_next: ptr::null(),
            size,
            type_index,
            _pad: 0,
        }
    }
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkSetLayoutBinding {
    pub(crate) binding: u32,
    pub(crate) descriptor_type: u32,
    pub(crate) descriptor_count: u32,
    pub(crate) stage_flags: u32,
    pub(crate) p_immutable_samplers: *const c_void,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkSetLayoutCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) binding_count: u32,
    pub(crate) p_bindings: *const VkSetLayoutBinding,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkPipelineLayoutCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) set_layout_count: u32,
    pub(crate) p_set_layouts: *const VkDescriptorSetLayout,
    pub(crate) push_constant_range_count: u32,
    pub(crate) p_push_constant_ranges: *const c_void,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkShaderModuleCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) code_size: usize,
    pub(crate) p_code: *const u32,
}

#[repr(C)]
struct VkShaderStageInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    stage: u32,
    module: VkShaderModule,
    p_name: *const c_char,
    p_specialization_info: *const c_void,
}

#[repr(C)]
struct VkComputePipelineCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    stage: VkShaderStageInfo,
    layout: VkPipelineLayout,
    base_handle: VkPipeline,
    base_index: i32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkPoolSize {
    pub(crate) ty: u32,
    pub(crate) count: u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkPoolCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) max_sets: u32,
    pub(crate) pool_size_count: u32,
    pub(crate) p_pool_sizes: *const VkPoolSize,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkSetAllocInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) pool: VkDescriptorPool,
    pub(crate) set_count: u32,
    pub(crate) p_set_layouts: *const VkDescriptorSetLayout,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkDescriptorBufferInfo {
    pub(crate) buffer: VkBuffer,
    pub(crate) offset: u64,
    pub(crate) range: u64,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkWriteSet {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) dst_set: VkDescriptorSet,
    pub(crate) dst_binding: u32,
    pub(crate) dst_array_element: u32,
    pub(crate) descriptor_count: u32,
    pub(crate) descriptor_type: u32,
    pub(crate) p_image_info: *const c_void,
    pub(crate) p_buffer_info: *const VkDescriptorBufferInfo,
    pub(crate) p_texel_view: *const c_void,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkCmdPoolCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) queue_family_index: u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkCmdAllocInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) pool: VkCommandPool,
    pub(crate) level: u32,
    pub(crate) count: u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkCmdBeginInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) p_inheritance_info: *const c_void,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkSubmitInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) wait_count: u32,
    pub(crate) p_wait_sems: *const c_void,
    pub(crate) p_wait_masks: *const u32,
    pub(crate) cmd_count: u32,
    pub(crate) p_cmds: *const VkCommandBuffer,
    pub(crate) signal_count: u32,
    pub(crate) p_signal_sems: *const c_void,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkFenceCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
}

/// `VkSemaphoreCreateInfo` (vulkan_core.h): 24 bytes, sType 9. Binary
/// semaphore; `flags` is reserved and must be 0 (timeline needs a
/// `VkSemaphoreTypeCreateInfo` in pNext).
#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkSemaphoreCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
}

// ---- WSI structs (vulkan_core.h KHR) ----------------------------------

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
#[allow(dead_code)]
pub(crate) struct VkExtent2D {
    pub(crate) width: u32,
    pub(crate) height: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
#[allow(dead_code)]
pub(crate) struct VkSurfaceCapabilitiesKHR {
    pub(crate) min_image_count: u32,
    pub(crate) max_image_count: u32,
    pub(crate) current_extent: VkExtent2D,
    pub(crate) min_image_extent: VkExtent2D,
    pub(crate) max_image_extent: VkExtent2D,
    pub(crate) max_image_array_layers: u32,
    pub(crate) supported_transforms: u32,
    pub(crate) current_transform: u32,
    pub(crate) supported_composite_alpha: u32,
    pub(crate) supported_usage_flags: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
#[allow(dead_code)]
pub(crate) struct VkSurfaceFormatKHR {
    pub(crate) format: u32,
    pub(crate) color_space: u32,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkXlibSurfaceCreateInfoKHR {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) dpy: *mut c_void,   // Display*
    pub(crate) window: u64,         // X11 Window (XID, unsigned long on 64-bit)
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkSwapchainCreateInfoKHR {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) surface: VkSurfaceKHR,
    pub(crate) min_image_count: u32,
    pub(crate) image_format: u32,
    pub(crate) image_color_space: u32,
    pub(crate) image_extent: VkExtent2D,
    pub(crate) image_array_layers: u32,
    pub(crate) image_usage: u32,
    pub(crate) image_sharing_mode: u32,
    pub(crate) queue_family_index_count: u32,
    pub(crate) p_queue_family_indices: *const u32,
    pub(crate) pre_transform: u32,
    pub(crate) composite_alpha: u32,
    pub(crate) present_mode: u32,
    pub(crate) clipped: u32, // VkBool32
    pub(crate) old_swapchain: VkSwapchainKHR,
}

#[repr(C)]
#[allow(dead_code)]
pub(crate) struct VkPresentInfoKHR {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) wait_semaphore_count: u32,
    pub(crate) p_wait_semaphores: *const u64, // VkSemaphore*
    pub(crate) swapchain_count: u32,
    pub(crate) p_swapchains: *const VkSwapchainKHR,
    pub(crate) p_image_indices: *const u32,
    pub(crate) p_results: *mut VkResult,
}

// ---- function table ---------------------------------------------------

macro_rules! vkfn {
    // GLOBAL commands only (resolvable with a NULL instance — loader
    // trampolines). Instance/device commands MUST go through `ifn`
    // (real instance) / `dproc` (real device): NULL-instance lookup
    // returns null for them and calling it segfaults (lavapipe SEGV).
    ($name:ident ( $( $arg:ident : $ty:ty ),* ) -> $ret:ty) => {
        #[allow(non_snake_case)]
        fn $name(&self, $( $arg : $ty ),*) -> $ret {
            let f: unsafe extern "C" fn( $( $ty ),* ) -> $ret =
                unsafe { std::mem::transmute(self.proc(stringify!($name))) };
            unsafe { f( $( $arg ),* ) }
        }
    };
}

/// Resolve an INSTANCE-level command through a real instance handle.
/// Panics loudly when the loader lacks it (never a null call).
#[allow(dead_code)]
pub(crate) fn ifn<T>(vk: &Vk, inst: VkInstance, name: &str) -> T
where
    T: Copy,
{
    let p = vk.iproc(inst, name);
    assert!(!p.is_null(), "vulkan {name} missing");
    unsafe { std::mem::transmute_copy::<*mut c_void, T>(&p) }
}

pub struct Vk {
    pub(crate) handle: *mut c_void,
    get_proc: GetProc,
}

/// `vkGetInstanceProcAddr` signature (see `Vk::load`): the loader
/// hands it back as an untyped pointer and the struct keeps it typed.
type GetProc = unsafe extern "C" fn(VkInstance, *const c_char) -> *mut c_void;

/// Parity mode only: the JS/GPU oracle gate is measured on llvmpipe
/// (see `fb_hud_pin.sh`, `check_js_gpu_parity.sh`), so in parity mode
/// the loader is pinned to that ICD before it initialises (the loader
/// reads `VK_ICD_FILENAMES` once — a later `setenv` is a no-op, cf.
/// `gpuleg.rs`). Trigger is `SH2_FB_PARITY=1` (set by the parity
/// renders / gates, not by ordinary game runs, so a real discrete GPU
/// is never shadowed by this). An explicit `VK_ICD_FILENAMES` /
/// `VK_DRIVER_FILES` from the environment always wins. Sets the env
/// var for this process only.
const PARITY_ICD: &str = "/usr/share/vulkan/icd.d/lvp_icd.json";

fn ensure_parity_icd() {
    let parity = matches!(std::env::var("SH2_FB_PARITY").as_deref(), Ok("1"));
    if !parity {
        return;
    }
    if std::env::var_os("VK_ICD_FILENAMES").is_some()
        || std::env::var_os("VK_DRIVER_FILES").is_some()
    {
        return; // explicit user driver choice wins
    }
    if std::path::Path::new(PARITY_ICD).is_file() {
        // Safety: set before the loader is dlopened/initialised on this
        // entry path (`Vk::load` is the single funnel through
        // `has_graphics_device`/`open_queue_device`/`ComputeRunner`).
        unsafe { std::env::set_var("VK_ICD_FILENAMES", PARITY_ICD); }
    }
}

impl Vk {
    /// dlopen the loader. Err on any failure (callers degrade to CPU).
    pub fn load() -> Result<Self, String> {
        ensure_parity_icd();
        let path = CString::new(lib_path()).map_err(|e| format!("vulkan lib path: {e}"))?;
        let handle = unsafe { dlopen(path.as_ptr(), RTLD_NOW) };
        if handle.is_null() {
            return Err(format!("dlopen {} failed (no Vulkan loader)", lib_path()));
        }
        let sym = CString::new("vkGetInstanceProcAddr").unwrap();
        let get_proc = unsafe { dlsym(handle, sym.as_ptr()) };
        if get_proc.is_null() {
            unsafe { dlclose(handle) };
            return Err("vkGetInstanceProcAddr missing".to_string());
        }
        Ok(Vk {
            handle,
            get_proc: unsafe { std::mem::transmute::<*mut c_void, GetProc>(get_proc) },
        })
    }

    pub(crate) fn proc(&self, name: &str) -> *mut c_void {
        let c = CString::new(name).unwrap();
        unsafe { (self.get_proc)(ptr::null_mut(), c.as_ptr()) }
    }

    pub(crate) fn iproc(&self, inst: VkInstance, name: &str) -> *mut c_void {
        let c = CString::new(name).unwrap();
        unsafe { (self.get_proc)(inst, c.as_ptr()) }
    }

    vkfn!(vkCreateInstance(p_create_info: *const VkInstanceCreateInfo, p_allocator: *const c_void, p_instance: *mut VkInstance) -> VkResult);

    #[allow(clippy::too_many_arguments)]
    pub(crate) fn dproc<T>(&self, inst: VkInstance, dev: VkDevice, name: &str) -> T
    where
        T: Copy,
    {
        // vkGetDeviceProcAddr must be resolved through a REAL instance
        // (NULL-instance lookup returns null — calling it segfaults).
        let gdpa: unsafe extern "C" fn(VkDevice, *const c_char) -> *mut c_void =
            unsafe { std::mem::transmute(self.iproc(inst, "vkGetDeviceProcAddr")) };
        let c = CString::new(name).unwrap();
        let p = unsafe { gdpa(dev, c.as_ptr()) };
        let p = if p.is_null() { self.proc(name) } else { p };
        assert!(!p.is_null(), "vulkan {name} missing");
        unsafe { std::mem::transmute_copy::<*mut c_void, T>(&p) }
    }
}

impl Drop for Vk {
    fn drop(&mut self) {
        unsafe { dlclose(self.handle) };
    }
}

#[allow(dead_code)]
pub(crate) fn vk_ok(what: &str, rc: VkResult) -> Result<(), String> {
    if rc == VK_SUCCESS {
        Ok(())
    } else {
        Err(format!("vulkan {what} failed: rc={rc}"))
    }
}

// ---- device detection -------------------------------------------------

/// True when a loader + ≥1 physical device with a compute queue exists.
/// Any failure ⇒ false (callers take the CPU path — doc §4.4 firewall).
///
/// The probe instance is destroyed before returning (and the loader
/// dlclosed via `Vk::drop`): an earlier revision leaked both to dodge a
/// lavapipe teardown race, but `ComputeRunner::drop` already destroys
/// device + instance on the same driver without faulting, and a leaked
/// probe per `--check`/test process is a real host-memory leak under
/// LSan. If lavapipe ever regresses here, the failure will be loud
/// (segfault) rather than a silent leak — see `RasterRunner::drop`.
pub fn has_compute_device() -> bool {
    match Vk::load() {
        Ok(vk) => match pick_probe_instance(&vk) {
            Ok(()) => true,
            Err(_) => false,
        },
        Err(_) => false,
    }
}

/// Runtime capability veto probe (graphics): true when a loader + ≥1 physical
/// device with a GRAPHICS queue exists (required by the fb0 raster path,
/// `RasterRunner`/graphics pipeline). Any failure ⇒ false (callers take the
/// exact CPU path; refuse > guess).
pub fn has_graphics_device() -> bool {
    match Vk::load() {
        Ok(vk) => match pick_probe_instance_bits(&vk, QUEUE_GRAPHICS_BIT, "graphics") {
            Ok(()) => true,
            Err(_) => false,
        },
        Err(_) => false,
    }
}

fn pick_probe_instance_bits(vk: &Vk, want_bits: u32, want_name: &'static str) -> Result<(), String> {
    let (inst, _, _) = pick_queue_device(vk, want_bits, want_name)?;
    let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
        ifn(vk, inst, "vkDestroyInstance");
    unsafe { destroy(inst, ptr::null()) };
    Ok(())
}

/// Probe body: create an instance, find a compute device, destroy the
/// instance. Takes the loaded `Vk` by reference so the caller owns the
/// loader lifetime (it drops — dlclose — on return).
fn pick_probe_instance(vk: &Vk) -> Result<(), String> {
    let (inst, _, _) = pick_queue_device(vk, QUEUE_COMPUTE_BIT, "compute")?;
    let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
        ifn(vk, inst, "vkDestroyInstance");
    unsafe { destroy(inst, ptr::null()) };
    Ok(())
}

/// First physical device with a compute-capable queue family.
fn pick_compute_device(vk: &Vk) -> Result<(VkInstance, VkPhysicalDevice, u32), String> {
    pick_queue_device(vk, QUEUE_COMPUTE_BIT, "compute")
}

/// Device open shared by the compute runner and the graphics
/// (`fb_draw`) runner: instance → physical device with a queue family
/// carrying `want_bits` → logical device + queue + memory properties.
/// On success the caller owns `inst` and `dev`; on failure the
/// instance is destroyed before returning.
#[allow(dead_code)]
pub(crate) struct OpenDevice {
    pub(crate) vk: Vk, // NOTE: Vk has a Drop (dlclose) — OpenDevice must NEVER grow one (see destroy_instance)
    pub(crate) inst: VkInstance,
    /// The physical device `dev` was created from. Kept so WSI surface and
    /// swapchain work happens on THE SAME device as the runner: picking a
    /// present-capable device independently is how the runner ended up on one
    /// GPU and the swapchain on another (rc=-4 / rc=-3).
    pub(crate) phys: VkPhysicalDevice,
    pub(crate) dev: VkDevice,
    pub(crate) queue: VkQueue,
    pub(crate) family: u32,
    pub(crate) mem_props: VkMemoryProps,
}

impl OpenDevice {
    /// Dead today (teardown lives in RasterRunner::drop by design) —
    /// kept for the future host-split owner that destroys explicitly.
    #[allow(dead_code)]
    /// The loader handle must outlive the instance destroy (the
    /// trampoline resolves through it). `Vk::drop` closes the
    /// loader — so the device/instance teardown belongs to the
    /// OWNER of the `OpenDevice` (RasterRunner::drop), never to a
    /// `Drop for OpenDevice`.
    pub(crate) fn destroy_instance(&self) {
        let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
            ifn(&self.vk, self.inst, "vkDestroyInstance");
        unsafe { destroy(self.inst, ptr::null()) };
    }
}

/// Create a Vulkan instance with VK_KHR_surface + VK_KHR_xlib_surface enabled.
/// The returned `Vk` owns the loader handle; the caller owns `inst`.
#[allow(dead_code)]
pub(crate) fn create_xlib_wsi_instance() -> Result<(Vk, VkInstance), String> {
    let vk = Vk::load()?;
    let exts: [*const c_char; 2] = [
        KHR_SURFACE_EXT.as_ptr() as *const c_char,
        KHR_XLIB_SURFACE_EXT.as_ptr() as *const c_char,
    ];
    let inst = create_instance_with_extensions(&vk, &exts)?;
    Ok((vk, inst))
}

/// Create an Xlib `VkSurfaceKHR` for `window` on `dpy` (X11 Display*).
/// Caller owns the returned surface and must destroy it with
/// `destroy_surface` before destroying the instance.
#[allow(dead_code)]
pub(crate) fn create_xlib_surface(
    vk: &Vk,
    inst: VkInstance,
    dpy: *mut c_void,
    window: u64,
) -> Result<VkSurfaceKHR, String> {
    let ci = VkXlibSurfaceCreateInfoKHR {
        s_type: STYPE_XLIB_SURFACE_CREATE_INFO_KHR,
        p_next: ptr::null(),
        flags: 0,
        dpy,
        window,
    };
    let mut surface: VkSurfaceKHR = 0;
    let create: unsafe extern "C" fn(
        VkInstance,
        *const VkXlibSurfaceCreateInfoKHR,
        *const c_void,
        *mut VkSurfaceKHR,
    ) -> VkResult = ifn(vk, inst, "vkCreateXlibSurfaceKHR");
    vk_ok("create-xlib-surface", unsafe {
        create(inst, &ci, ptr::null(), &mut surface)
    })?;
    Ok(surface)
}

#[allow(dead_code)]
pub(crate) fn destroy_surface(vk: &Vk, inst: VkInstance, surface: VkSurfaceKHR) {
    if surface == 0 {
        return;
    }
    let destroy: unsafe extern "C" fn(VkInstance, VkSurfaceKHR, *const c_void) -> () =
        ifn(vk, inst, "vkDestroySurfaceKHR");
    unsafe { destroy(inst, surface, ptr::null()) };
}

#[allow(dead_code)]
pub(crate) fn get_physical_device_surface_support_khr(
    vk: &Vk,
    inst: VkInstance,
    phys: VkPhysicalDevice,
    queue_family: u32,
    surface: VkSurfaceKHR,
) -> Result<bool, String> {
    let f: unsafe extern "C" fn(VkPhysicalDevice, u32, VkSurfaceKHR, *mut u32) -> VkResult =
        ifn(vk, inst, "vkGetPhysicalDeviceSurfaceSupportKHR");
    let mut supported: u32 = 0;
    vk_ok("get-physical-device-surface-support", unsafe {
        f(phys, queue_family, surface, &mut supported)
    })?;
    Ok(supported != 0)
}

#[allow(dead_code)]
pub(crate) fn get_physical_device_surface_capabilities_khr(
    vk: &Vk,
    inst: VkInstance,
    phys: VkPhysicalDevice,
    surface: VkSurfaceKHR,
) -> Result<VkSurfaceCapabilitiesKHR, String> {
    let f: unsafe extern "C" fn(
        VkPhysicalDevice,
        VkSurfaceKHR,
        *mut VkSurfaceCapabilitiesKHR,
    ) -> VkResult = ifn(vk, inst, "vkGetPhysicalDeviceSurfaceCapabilitiesKHR");
    let mut caps = VkSurfaceCapabilitiesKHR::default();
    vk_ok("get-physical-device-surface-capabilities", unsafe {
        f(phys, surface, &mut caps)
    })?;
    Ok(caps)
}

#[allow(dead_code)]
pub(crate) fn get_physical_device_surface_formats_khr(
    vk: &Vk,
    inst: VkInstance,
    phys: VkPhysicalDevice,
    surface: VkSurfaceKHR,
) -> Result<Vec<VkSurfaceFormatKHR>, String> {
    let f: unsafe extern "C" fn(
        VkPhysicalDevice,
        VkSurfaceKHR,
        *mut u32,
        *mut VkSurfaceFormatKHR,
    ) -> VkResult = ifn(vk, inst, "vkGetPhysicalDeviceSurfaceFormatsKHR");
    let mut n: u32 = 0;
    vk_ok("get-physical-device-surface-formats", unsafe {
        f(phys, surface, &mut n, ptr::null_mut())
    })?;
    let mut out = vec![VkSurfaceFormatKHR::default(); n as usize];
    vk_ok("get-physical-device-surface-formats", unsafe {
        f(phys, surface, &mut n, out.as_mut_ptr())
    })?;
    out.truncate(n as usize);
    Ok(out)
}

#[allow(dead_code)]
pub(crate) fn get_physical_device_surface_present_modes_khr(
    vk: &Vk,
    inst: VkInstance,
    phys: VkPhysicalDevice,
    surface: VkSurfaceKHR,
) -> Result<Vec<u32>, String> {
    let f: unsafe extern "C" fn(
        VkPhysicalDevice,
        VkSurfaceKHR,
        *mut u32,
        *mut u32,
    ) -> VkResult = ifn(vk, inst, "vkGetPhysicalDeviceSurfacePresentModesKHR");
    let mut n: u32 = 0;
    vk_ok("get-physical-device-surface-present-modes", unsafe {
        f(phys, surface, &mut n, ptr::null_mut())
    })?;
    let mut out = vec![0u32; n as usize];
    vk_ok("get-physical-device-surface-present-modes", unsafe {
        f(phys, surface, &mut n, out.as_mut_ptr())
    })?;
    out.truncate(n as usize);
    Ok(out)
}

#[allow(dead_code)]
pub(crate) fn create_swapchain_khr(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
    ci: &VkSwapchainCreateInfoKHR,
) -> Result<VkSwapchainKHR, String> {
    let f: unsafe extern "C" fn(
        VkDevice,
        *const VkSwapchainCreateInfoKHR,
        *const c_void,
        *mut VkSwapchainKHR,
    ) -> VkResult = vk.dproc(inst, dev, "vkCreateSwapchainKHR");
    let mut sc: VkSwapchainKHR = 0;
    vk_ok("create-swapchain", unsafe {
        f(dev, ci, ptr::null(), &mut sc)
    })?;
    Ok(sc)
}

#[allow(dead_code)]
pub(crate) fn destroy_swapchain_khr(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
    swapchain: VkSwapchainKHR,
) {
    if swapchain == 0 {
        return;
    }
    let f: unsafe extern "C" fn(VkDevice, VkSwapchainKHR, *const c_void) -> () =
        vk.dproc(inst, dev, "vkDestroySwapchainKHR");
    unsafe { f(dev, swapchain, ptr::null()) };
}

#[allow(dead_code)]
pub(crate) fn get_swapchain_images_khr(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
    swapchain: VkSwapchainKHR,
) -> Result<Vec<VkImage>, String> {
    let f: unsafe extern "C" fn(
        VkDevice,
        VkSwapchainKHR,
        *mut u32,
        *mut VkImage,
    ) -> VkResult = vk.dproc(inst, dev, "vkGetSwapchainImagesKHR");
    let mut n: u32 = 0;
    vk_ok("get-swapchain-images", unsafe {
        f(dev, swapchain, &mut n, ptr::null_mut())
    })?;
    let mut out = vec![0u64; n as usize];
    vk_ok("get-swapchain-images", unsafe {
        f(dev, swapchain, &mut n, out.as_mut_ptr())
    })?;
    out.truncate(n as usize);
    Ok(out)
}

/// Create a binary semaphore (the WSI acquire/render-done handoff between
/// `vkAcquireNextImageKHR`, the queue submit and `vkQueuePresentKHR`).
#[allow(dead_code)]
pub(crate) fn create_semaphore(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
) -> Result<VkSemaphore, String> {
    let f: unsafe extern "C" fn(
        VkDevice,
        *const VkSemaphoreCreateInfo,
        *const c_void,
        *mut VkSemaphore,
    ) -> VkResult = vk.dproc(inst, dev, "vkCreateSemaphore");
    let ci = VkSemaphoreCreateInfo {
        s_type: STYPE_SEMAPHORE_CREATE_INFO,
        p_next: ptr::null(),
        flags: 0,
    };
    let mut sem: VkSemaphore = 0;
    vk_ok("create-semaphore", unsafe {
        f(dev, &ci, ptr::null(), &mut sem)
    })?;
    Ok(sem)
}

#[allow(dead_code)]
pub(crate) fn destroy_semaphore(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
    semaphore: VkSemaphore,
) {
    if semaphore == 0 {
        return;
    }
    let f: unsafe extern "C" fn(VkDevice, VkSemaphore, *const c_void) -> () =
        vk.dproc(inst, dev, "vkDestroySemaphore");
    unsafe { f(dev, semaphore, ptr::null()) };
}

#[allow(dead_code)]
pub(crate) fn acquire_next_image_khr(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
    swapchain: VkSwapchainKHR,
    timeout_ns: u64,
    semaphore: u64,
    fence: u64,
) -> Result<u32, VkResult> {
    let f: unsafe extern "C" fn(
        VkDevice,
        VkSwapchainKHR,
        u64,
        u64,
        u64,
        *mut u32,
    ) -> VkResult = vk.dproc(inst, dev, "vkAcquireNextImageKHR");
    let mut idx: u32 = 0;
    let rc = unsafe { f(dev, swapchain, timeout_ns, semaphore, fence, &mut idx) };
    if rc == VK_SUCCESS {
        Ok(idx)
    } else {
        Err(rc)
    }
}

#[allow(dead_code)]
pub(crate) fn queue_present_khr(
    vk: &Vk,
    inst: VkInstance,
    dev: VkDevice,
    queue: VkQueue,
    present: &VkPresentInfoKHR,
) -> VkResult {
    let f: unsafe extern "C" fn(VkQueue, *const VkPresentInfoKHR) -> VkResult =
        vk.dproc(inst, dev, "vkQueuePresentKHR");
    unsafe { f(queue, present) }
}

/// Open a graphics device that supports present to `surface`, enabling
/// `VK_KHR_swapchain`. Takes ownership of `vk`+`inst` (destroys `inst` on
/// error). The caller is responsible for destroying `surface` (it is not
/// owned by the returned `OpenDevice`).
#[allow(dead_code)]
pub(crate) fn open_queue_device_for_xlib_wsi(
    vk: Vk,
    inst: VkInstance,
    surface: VkSurfaceKHR,
) -> Result<OpenDevice, String> {
    let dev_exts: [*const c_char; 1] = [KHR_SWAPCHAIN_EXT.as_ptr() as *const c_char];
    open_device_for_surface(vk, inst, surface, QUEUE_GRAPHICS_BIT, "graphics+present", &dev_exts)
}

/// Open a device whose queue family carries `want_bits` and (when `surface`
/// is non-zero) supports present to `surface`. Enables `device_exts`.
/// Takes ownership of `vk`+`inst` (destroys `inst` on error).
#[allow(dead_code)]
pub(crate) fn open_device_for_surface(
    vk: Vk,
    inst: VkInstance,
    surface: VkSurfaceKHR,
    want_bits: u32,
    want_name: &str,
    device_exts: &[*const c_char],
) -> Result<OpenDevice, String> {
    let surface_opt = if surface == 0 { None } else { Some(surface) };
    let (phys, family) = match pick_queue_device_on_instance(&vk, inst, want_bits, want_name, surface_opt) {
        Ok(v) => v,
        Err(e) => {
            destroy_instance_raw(&vk, inst);
            return Err(e);
        }
    };
    let prio = [1.0f32];
    let qci = VkDeviceQueueCreateInfo {
        s_type: STYPE_DEVICE_QUEUE_CREATE_INFO,
        p_next: ptr::null(),
        flags: 0,
        family_index: family,
        queue_count: 1,
        p_priorities: prio.as_ptr(),
    };
    let mut feats: [u32; 55] = [0; 55];
    let got = {
        let gp: Option<unsafe extern "C" fn(VkPhysicalDevice, *mut [u32; 55]) -> ()> =
            Some(ifn(&vk, inst, "vkGetPhysicalDeviceFeatures"));
        match gp {
            Some(f) => {
                unsafe { f(phys, &mut feats) };
                true
            }
            None => false,
        }
    };
    let mut en: [u32; 55] = [0; 55];
    if got {
        if feats[4] != 0 {
            en[4] = 1;
        } // geometryShader
        if feats[39] != 0 {
            en[39] = 1;
        } // shaderFloat64
        if feats[40] != 0 {
            en[40] = 1;
        } // shaderInt64
    }
    let dci = VkDeviceCreateInfo {
        s_type: STYPE_DEVICE_CREATE_INFO,
        p_next: ptr::null(),
        flags: 0,
        queue_create_info_count: 1,
        p_queue_create_infos: &qci,
        enabled_layer_count: 0,
        pp_enabled_layer_names: ptr::null(),
        enabled_extension_count: device_exts.len() as u32,
        pp_enabled_extension_names: if device_exts.is_empty() {
            ptr::null()
        } else {
            device_exts.as_ptr()
        },
        p_enabled_features: en.as_ptr() as *const c_void,
    };
    let mut dev: VkDevice = ptr::null_mut();
    let create_dev: unsafe extern "C" fn(
        VkPhysicalDevice,
        *const VkDeviceCreateInfo,
        *const c_void,
        *mut VkDevice,
    ) -> VkResult = ifn(&vk, inst, "vkCreateDevice");
    let r = unsafe { create_dev(phys, &dci, ptr::null(), &mut dev) };
    if r != VK_SUCCESS {
        destroy_instance_raw(&vk, inst);
        return Err(format!("vulkan create-device failed: rc={r}"));
    }
    let mut queue: VkQueue = ptr::null_mut();
    let get_queue: unsafe extern "C" fn(VkDevice, u32, u32, *mut VkQueue) -> () =
        vk.dproc(inst, dev, "vkGetDeviceQueue");
    unsafe { get_queue(dev, family, 0, &mut queue) };
    let mut mem_props = VkMemoryProps {
        type_count: 0,
        types: [VkMemoryType {
            property_flags: 0,
            heap_index: 0,
        }; 32],
        heap_count: 0,
        heaps: [VkMemoryHeap {
            size: 0,
            flags: 0,
            _pad: 0,
        }; 16],
    };
    let get_mem_props: unsafe extern "C" fn(VkPhysicalDevice, *mut VkMemoryProps) -> () =
        ifn(&vk, inst, "vkGetPhysicalDeviceMemoryProperties");
    unsafe { get_mem_props(phys, &mut mem_props) };
    Ok(OpenDevice {
        vk,
        inst,
        phys,
        dev,
        queue,
        family,
        mem_props,
    })
}

/// Open the first device whose queue family carries `want_bits`
/// (`QUEUE_GRAPHICS_BIT` covers compute on every real ICD; lavapipe
/// exposes both on family 0). Queue creation asks for exactly the
/// bits wanted, so the family is sufficient for the caller's use.
#[allow(dead_code)]
pub(crate) fn open_queue_device(
    want_bits: u32,
    want_name: &'static str,
) -> Result<OpenDevice, String> {
    let vk = Vk::load()?;
    let (inst, phys, family) = pick_queue_device(&vk, want_bits, want_name)?;
    let prio = [1.0f32];
    let qci = VkDeviceQueueCreateInfo {
        s_type: STYPE_DEVICE_QUEUE_CREATE_INFO,
        p_next: ptr::null(),
        flags: 0,
        family_index: family,
        queue_count: 1,
        p_priorities: prio.as_ptr(),
    };
    // Enable features used by the HW block shaders (geometry + float64 for
    // oracleblocks clip/frag; int64 for the tris path). Indices follow
    // VkPhysicalDeviceFeatures field order.
    let mut feats: [u32; 55] = [0; 55];
    let got = {
        let gp: Option<unsafe extern "C" fn(VkPhysicalDevice, *mut [u32; 55]) -> ()> =
            Some(ifn(&vk, inst, "vkGetPhysicalDeviceFeatures"));
        match gp { Some(f) => { unsafe { f(phys, &mut feats) }; true } None => false }
    };
    let mut en: [u32; 55] = [0; 55];
    if got {
        if feats[4] != 0 { en[4] = 1; }   // geometryShader
        if feats[39] != 0 { en[39] = 1; } // shaderFloat64
        if feats[40] != 0 { en[40] = 1; } // shaderInt64
    }
    let dci = VkDeviceCreateInfo {
        s_type: STYPE_DEVICE_CREATE_INFO,
        p_next: ptr::null(),
        flags: 0,
        queue_create_info_count: 1,
        p_queue_create_infos: &qci,
        enabled_layer_count: 0,
        pp_enabled_layer_names: ptr::null(),
        enabled_extension_count: 0,
        pp_enabled_extension_names: ptr::null(),
        p_enabled_features: en.as_ptr() as *const c_void,
    };
    let mut dev: VkDevice = ptr::null_mut();
    let create_dev: unsafe extern "C" fn(
        VkPhysicalDevice,
        *const VkDeviceCreateInfo,
        *const c_void,
        *mut VkDevice,
    ) -> VkResult = ifn(&vk, inst, "vkCreateDevice");
    let r = unsafe { create_dev(phys, &dci, ptr::null(), &mut dev) };
    if r != VK_SUCCESS {
        let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
            ifn(&vk, inst, "vkDestroyInstance");
        unsafe { destroy(inst, ptr::null()) };
        return Err(format!("vulkan create-device failed: rc={r}"));
    }
    let mut queue: VkQueue = ptr::null_mut();
    let get_queue: unsafe extern "C" fn(VkDevice, u32, u32, *mut VkQueue) -> () =
        vk.dproc(inst, dev, "vkGetDeviceQueue");
    unsafe { get_queue(dev, family, 0, &mut queue) };
    let mut mem_props = VkMemoryProps {
        type_count: 0,
        types: [VkMemoryType {
            property_flags: 0,
            heap_index: 0,
        }; 32],
        heap_count: 0,
        heaps: [VkMemoryHeap {
            size: 0,
            flags: 0,
            _pad: 0,
        }; 16],
    };
    let get_mem_props: unsafe extern "C" fn(VkPhysicalDevice, *mut VkMemoryProps) -> () =
        ifn(&vk, inst, "vkGetPhysicalDeviceMemoryProperties");
    unsafe { get_mem_props(phys, &mut mem_props) };
    Ok(OpenDevice {
        vk,
        inst,
        phys,
        dev,
        queue,
        family,
        mem_props,
    })
}

/// Who we actually opened. The C side refuses frames with a reason line, and
/// "which device refused?" is the first question a refusal raises: the same
/// message on a discrete GPU means "the shader draws wrong", on the software
/// ICD it means "you are on the software ICD". Filled by [`pick_queue_device`]
/// on every successful open and read back through
/// `bash_o4_fb_gpu_device_name`.
static DEVICE_SUMMARY: Mutex<Option<String>> = Mutex::new(None);

/// The device the last successful open picked, or "" when nothing has
/// opened yet. Cheap to call from FFI: a lock, a clone.
#[allow(dead_code)]
pub(crate) fn device_summary() -> String {
    match DEVICE_SUMMARY.lock() {
        Ok(g) => g.clone().unwrap_or_default(),
        Err(_) => String::new(),
    }
}

/// Name the device we are about to draw on: `vkGetPhysicalDeviceProperties`
/// into an oversized buffer, then the ABI-stable prefix only — apiVersion at
/// 0, driverVersion at 4, vendorID at 8, deviceID at 12, deviceType at 16,
/// deviceName[256] at 20. The full struct is ~800 bytes and mirroring all of
/// `VkPhysicalDeviceLimits` would be a second source of truth for no gain;
/// the buffer is oversized because the call writes ALL of it.
///
/// Failure here must never break a run: the properties entry point is core
/// Vulkan 1.0, but the symbol is probed, not assumed, and a missing one
/// leaves the summary empty rather than asserting inside a diagnostic.
fn record_device_summary(vk: &Vk, inst: VkInstance, dev: VkPhysicalDevice) {
    if let Some(p) = device_props(vk, inst, dev) {
        if let Ok(mut g) = DEVICE_SUMMARY.lock() {
            *g = Some(p.summary());
        }
    }
}

/// The fields of `VkPhysicalDeviceProperties` device selection needs, read
/// from the ABI-stable prefix of an oversized buffer (`vkGetPhysicalDeviceProperties`
/// writes ALL ~800 bytes, and mirroring `VkPhysicalDeviceLimits` would be a
/// second source of truth for no gain): apiVersion at 0, driverVersion at 4,
/// vendorID at 8, deviceID at 12, deviceType at 16, deviceName[256] at 20.
struct DeviceProps {
    api: u32,
    driver: u32,
    vendor: u16,
    device: u32,
    kind: u32,
    name: String,
}

impl DeviceProps {
    fn kind_name(&self) -> &'static str {
        match self.kind {
            1 => "integrated",
            2 => "discrete",
            3 => "virtual",
            4 => "CPU/software",
            _ => "other",
        }
    }

    /// `"<name>" type=<kind> vendor=0x… device=0x… api=… driver=0x…`.
    fn summary(&self) -> String {
        format!(
            "\"{}\" type={} vendor=0x{:04x} device=0x{:04x} api={}.{}.{} driver=0x{:08x}",
            self.name,
            self.kind_name(),
            self.vendor,
            self.device,
            self.api >> 22,
            (self.api >> 12) & 0x3FF,
            self.api & 0xFFF,
            self.driver
        )
    }
}

/// `None` when the properties symbol is missing (never on a real loader —
/// core Vulkan 1.0). A diagnostic must never assert, so callers degrade to
/// "unknown kind" instead of failing.
fn device_props(vk: &Vk, inst: VkInstance, dev: VkPhysicalDevice) -> Option<DeviceProps> {
    let p = vk.iproc(inst, "vkGetPhysicalDeviceProperties");
    if p.is_null() {
        return None;
    }
    let get_props: unsafe extern "C" fn(VkPhysicalDevice, *mut c_void) =
        unsafe { std::mem::transmute_copy::<*mut c_void, _>(&p) };
    let mut raw = [0u8; 2048];
    unsafe { get_props(dev, raw.as_mut_ptr() as *mut c_void) };
    let at = |o: usize| u32::from_ne_bytes([raw[o], raw[o + 1], raw[o + 2], raw[o + 3]]);
    let end = raw[20..276].iter().position(|b| *b == 0).unwrap_or(256);
    Some(DeviceProps {
        api: at(0),
        driver: at(4),
        vendor: (at(8) & 0xFFFF) as u16,
        device: at(12),
        kind: at(16),
        name: String::from_utf8_lossy(&raw[20..20 + end]).to_string(),
    })
}

/// Kind tie-break among devices that are EQUALLY able to present to the
/// surface. It is no longer the primary key: "which GPU the display is wired
/// to" is a surface question (`vkGetPhysicalDeviceSurfaceSupportKHR`), and
/// ranking kinds alone is what let the runner open the render-only discrete
/// card while the swapchain went to the integrated one. INTEGRATED still ranks
/// first among equals because on this Optimus box panel present support has
/// historically only been reliable there; the explicit override
/// (`SH2_FB_GPU_DEVICE`) exists for when the panel is wired elsewhere.
fn device_rank(kind: u32) -> u8 {
    match kind {
        1 => 4, // INTEGRATED_GPU
        2 => 3, // DISCRETE_GPU
        3 => 2, // VIRTUAL_GPU
        0 => 1, // OTHER
        _ => 0, // CPU_GPU (llvmpipe/lavapipe) and anything unknown
    }
}

/// Score for the composite key: present-capable beats every non-present
/// device, and `device_rank` only breaks ties within a present class. A
/// surface-less pick treats every device as present-capable (the constraint
/// does not apply), which reduces to the old kind ranking.
const PRESENT_TIER: u16 = 16;
fn selection_score(present_capable: bool, kind: u32) -> u16 {
    let tier = if present_capable { PRESENT_TIER } else { 0 };
    tier + device_rank(kind) as u16
}

/// Explicit GPU selection override from `SH2_FB_GPU_DEVICE`:
/// `intel` | `nvidia` | `amd` | `<vendor:device>` in hex (e.g. `10de:1e91`) |
/// a case-insensitive substring of the device name.
#[derive(Clone, Debug)]
enum GpuOverride {
    Vendor(u16),
    VendorDevice(u16, u32),
    Name(String),
}

impl GpuOverride {
    fn matches(&self, p: &DeviceProps) -> bool {
        match self {
            GpuOverride::Vendor(v) => p.vendor == *v,
            GpuOverride::VendorDevice(v, d) => p.vendor == *v && p.device == *d,
            GpuOverride::Name(n) => p.name.to_ascii_lowercase().contains(n.as_str()),
        }
    }

    fn describe(&self) -> String {
        match self {
            GpuOverride::Vendor(v) => format!("vendor 0x{v:04x}"),
            GpuOverride::VendorDevice(v, d) => format!("vendor 0x{v:04x} device 0x{d:04x}"),
            GpuOverride::Name(n) => format!("name substring \"{n}\""),
        }
    }
}

fn parse_gpu_override(raw: Option<String>) -> Option<GpuOverride> {
    let s = raw?;
    let s = s.trim();
    if s.is_empty() {
        return None;
    }
    let low = s.to_ascii_lowercase();
    let vendor = match low.as_str() {
        "intel" => Some(0x8086u16),
        "nvidia" => Some(0x10de),
        "amd" => Some(0x1002),
        _ => None,
    };
    if let Some(v) = vendor {
        return Some(GpuOverride::Vendor(v));
    }
    if let Some((v, d)) = low.split_once(':') {
        let hex16 = |t: &str| u16::from_str_radix(t.trim().trim_start_matches("0x"), 16).ok();
        let hex32 = |t: &str| u32::from_str_radix(t.trim().trim_start_matches("0x"), 16).ok();
        if let (Some(v), Some(d)) = (hex16(v), hex32(d)) {
            return Some(GpuOverride::VendorDevice(v, d));
        }
    }
    Some(GpuOverride::Name(low))
}

/// One-shot diagnostics: warn at most once about an override that cannot be
/// honoured, so a per-frame re-open does not spam the log.
static OVERRIDE_WARNED: Mutex<bool> = Mutex::new(false);

/// Diagnostics channel for device selection. stderr is NOT enough: a
/// transpiled program does `freopen("/dev/null", "w", stderr)` at startup, so
/// the selection line has to land in the same file the C device layer logs to
/// (`SH2_FB_GPU_LOG`, default `/tmp/sh2-fb-gpu.log`, same one-line record
/// format). Both are written; the file write is gated exactly like
/// `gpu_log` in sh2perl/runtime/fb_gpu.c, so a CPU-only run stays silent.
fn device_log(tag: &str, msg: &str) {
    // The picker runs more than once per process (capability probe, then the
    // real open), so an identical consecutive line is the same decision — log
    // it once.
    static LAST: Mutex<Option<String>> = Mutex::new(None);
    if let Ok(mut last) = LAST.lock() {
        if last.as_deref() == Some(msg) {
            return;
        }
        *last = Some(msg.to_string());
    }
    eprintln!("fb_gpu: {msg}");
    let explicit_log = std::env::var("SH2_FB_GPU_LOG")
        .map(|v| !v.is_empty())
        .unwrap_or(false);
    let gpu_enabled = std::env::var("SH2_FB_GPU").map(|v| v == "1").unwrap_or(false);
    if !explicit_log && !gpu_enabled {
        return;
    }
    let path = std::env::var("SH2_FB_GPU_LOG")
        .ok()
        .filter(|p| !p.is_empty())
        .unwrap_or_else(|| "/tmp/sh2-fb-gpu.log".to_string());
    if let Ok(mut f) = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&path)
    {
        use std::io::Write;
        let _ = writeln!(f, "[fb_gpu pid={}] {}: {msg}", std::process::id(), tag);
    }
}

/// Same channel, for diagnostics raised outside this module (fb_draw's WSI
/// setup): one line to stderr and to the `SH2_FB_GPU_LOG` file.
#[allow(dead_code)]
pub(crate) fn device_log_line(tag: &str, msg: &str) {
    device_log(tag, msg);
}

fn warn_override_once(msg: String) {
    let mut warned = match OVERRIDE_WARNED.lock() {
        Ok(g) => g,
        Err(_) => return,
    };
    if !*warned {
        *warned = true;
        device_log("device", &msg);
    }
}

/// Create a Vulkan instance with the given enabled extensions.
#[allow(dead_code)]
pub(crate) fn create_instance_with_extensions(
    vk: &Vk,
    ext_names: &[*const c_char],
) -> Result<VkInstance, String> {
    let ai = VkApplicationInfo {
        s_type: STYPE_APPLICATION_INFO,
        p_next: ptr::null(),
        p_app_name: ptr::null(),
        app_version: 0,
        p_engine_name: ptr::null(),
        engine_version: 0,
        api_version: API_VERSION_1_1,
    };
    let ci = VkInstanceCreateInfo {
        s_type: STYPE_INSTANCE_CREATE_INFO,
        p_next: ptr::null(),
        flags: 0,
        p_app_info: &ai,
        enabled_layer_count: 0,
        pp_enabled_layer_names: ptr::null(),
        enabled_extension_count: ext_names.len() as u32,
        pp_enabled_extension_names: if ext_names.is_empty() {
            ptr::null()
        } else {
            ext_names.as_ptr()
        },
    };
    let mut inst: VkInstance = ptr::null_mut();
    vk_ok(
        "create-instance",
        vk.vkCreateInstance(&ci, ptr::null(), &mut inst),
    )?;
    Ok(inst)
}

fn destroy_instance_raw(vk: &Vk, inst: VkInstance) {
    let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
        ifn(vk, inst, "vkDestroyInstance");
    unsafe { destroy(inst, ptr::null()) };
}

/// One candidate physical device, with the queue family a device created from
/// it would use.
struct DeviceCand {
    dev: VkPhysicalDevice,
    fam: u32,
    present_capable: bool,
    score: u16,
    props: Option<DeviceProps>,
    matched_override: bool,
}

fn pick_queue_device_on_instance(
    vk: &Vk,
    inst: VkInstance,
    want_bits: u32,
    want_name: &str,
    present_surface: Option<VkSurfaceKHR>,
) -> Result<(VkPhysicalDevice, u32), String> {
    let enum_devs: unsafe extern "C" fn(VkInstance, *mut u32, *mut VkPhysicalDevice) -> VkResult =
        ifn(vk, inst, "vkEnumeratePhysicalDevices");
    let qfam_props: unsafe extern "C" fn(
        VkPhysicalDevice,
        *mut u32,
        *mut VkQueueFamilyProps,
    ) -> () = ifn(vk, inst, "vkGetPhysicalDeviceQueueFamilyProperties");
    let get_surface_support: Option<
        unsafe extern "C" fn(VkPhysicalDevice, u32, VkSurfaceKHR, *mut u32) -> VkResult,
    > = present_surface.map(|_| ifn(vk, inst, "vkGetPhysicalDeviceSurfaceSupportKHR"));

    let mut n: u32 = 0;
    vk_ok("enum-devices", unsafe {
        enum_devs(inst, &mut n, ptr::null_mut())
    })?;
    if n == 0 {
        return Err("no physical devices".to_string());
    }
    let mut devs = vec![ptr::null_mut(); n as usize];
    vk_ok("enum-devices", unsafe {
        enum_devs(inst, &mut n, devs.as_mut_ptr())
    })?;

    let override_raw = std::env::var("SH2_FB_GPU_DEVICE").ok();
    let ov = parse_gpu_override(override_raw.clone());

    // Rank every candidate instead of taking the first. The PRIMARY key is
    // present capability on the caller's surface (see selection_score): a
    // device that cannot present to the window must not beat one that can,
    // no matter what kind it is. Ties keep enumeration order (strictly
    // greater wins).
    let mut cands: Vec<DeviceCand> = Vec::new();
    for d in devs {
        let mut m: u32 = 0;
        unsafe { qfam_props(d, &mut m, ptr::null_mut()) };
        let mut fams = vec![
            VkQueueFamilyProps {
                flags: 0,
                count: 0,
                _timestamp_bits: 0,
                _granularity: [0; 3]
            };
            m as usize
        ];
        unsafe { qfam_props(d, &mut m, fams.as_mut_ptr()) };
        // Prefer one family carrying BOTH `want_bits` and present support
        // (the swapchain and the draws share the queue); fall back to a plain
        // `want_bits` family so a non-present device can still be chosen when
        // nothing on this surface can present (fb_draw then refuses WSI with
        // a precise message instead of the picker failing to open at all).
        let mut present_fam: Option<u32> = None;
        let mut plain_fam: Option<u32> = None;
        for (i, f) in fams.iter().enumerate() {
            if f.flags & want_bits != want_bits || f.count == 0 {
                continue;
            }
            if plain_fam.is_none() {
                plain_fam = Some(i as u32);
            }
            if let (Some(surface), Some(get_sup)) = (present_surface, get_surface_support) {
                let mut supported: u32 = 0;
                let rc = unsafe { get_sup(d, i as u32, surface, &mut supported) };
                if rc == VK_SUCCESS && supported != 0 {
                    present_fam = Some(i as u32);
                    break;
                }
            }
        }
        let Some(fam) = present_fam.or(plain_fam) else {
            continue;
        };
        let present_capable = match present_surface {
            None => true, // no surface = no present constraint
            Some(_) => present_fam.is_some(),
        };
        let props = device_props(vk, inst, d);
        let kind = props.as_ref().map(|p| p.kind).unwrap_or(0);
        let matched_override = match (&ov, &props) {
            (Some(o), Some(p)) => o.matches(p),
            _ => false,
        };
        cands.push(DeviceCand {
            dev: d,
            fam,
            present_capable,
            score: selection_score(present_capable, kind),
            props,
            matched_override,
        });
    }
    if cands.is_empty() {
        return Err(format!("no {want_name} queue"));
    }

    // Surface-aware best: highest score, ties keep enumeration order.
    let best_idx = |pool: &[usize]| -> usize {
        let mut bi = pool[0];
        for &i in &pool[1..] {
            if cands[i].score > cands[bi].score {
                bi = i;
            }
        }
        bi
    };
    let all: Vec<usize> = (0..cands.len()).collect();
    let surface_aware = best_idx(&all);

    let has_surface = present_surface.is_some();
    let (chosen, from_override) = match &ov {
        Some(o) => {
            let matching: Vec<usize> = all
                .iter()
                .copied()
                .filter(|&i| cands[i].matched_override)
                .collect();
            match matching.iter().copied().find(|&i| cands[i].present_capable) {
                Some(i) => (i, true),
                None => {
                    // The override is a request, not a mandate: honouring it
                    // would hand the swapchain a device that cannot present.
                    match matching.first() {
                        Some(&i) => warn_override_once(format!(
                            "SH2_FB_GPU_DEVICE={} ({}) matched \"{}\", which does not support present on this surface; falling back to the surface-aware choice",
                            override_raw.as_deref().unwrap_or("?"),
                            o.describe(),
                            cands[i].props.as_ref().map(|p| p.name.as_str()).unwrap_or("?")
                        )),
                        None => warn_override_once(format!(
                            "SH2_FB_GPU_DEVICE={} ({}) matched no enumerable device; falling back to the surface-aware choice",
                            override_raw.as_deref().unwrap_or("?"),
                            o.describe()
                        )),
                    }
                    (surface_aware, false)
                }
            }
        }
        None => (surface_aware, false),
    };

    let c = &cands[chosen];
    let p = c.props.as_ref();
    let (name, vendor, device, kind_name) = match p {
        Some(p) => (p.name.as_str(), p.vendor, p.device, p.kind_name()),
        None => ("<properties unavailable>", 0u16, 0u32, "unknown"),
    };
    device_log(
        "device",
        &format!(
            "chosen device \"{}\" vendor=0x{:04x} device=0x{:04x} kind={} present-capable={} source={} family={}",
            name,
            vendor,
            device,
            kind_name,
            if !has_surface {
                "n/a (no surface)"
            } else if c.present_capable {
                "yes"
            } else {
                "no"
            },
            if from_override { "SH2_FB_GPU_DEVICE" } else { "surface-aware-rank" },
            c.fam
        ),
    );
    record_device_summary(vk, inst, c.dev);
    Ok((c.dev, c.fam))
}

fn pick_queue_device(
    vk: &Vk,
    want_bits: u32,
    want_name: &str,
) -> Result<(VkInstance, VkPhysicalDevice, u32), String> {
    let inst = create_instance_with_extensions(vk, &[])?;
    match pick_queue_device_on_instance(vk, inst, want_bits, want_name, None) {
        Ok((phys, fam)) => Ok((inst, phys, fam)),
        Err(e) => {
            destroy_instance_raw(vk, inst);
            Err(e)
        }
    }
}

// ---- minimal compute runner (M3 proof vehicle) -------------------------

/// One-shot compute dispatch over the emitter's buffer contract:
/// binding 0 = read-only `in_data[]`, binding 1 = `out[]` (int64).
/// Returns the full out buffer. Host-visible coherent memory throughout
/// (v1 — device-local + staging is P3).
pub struct ComputeRunner {
    vk: Vk,
    inst: VkInstance,
    dev: VkDevice,
    queue: VkQueue,
    family: u32,
    mem_props: VkMemoryProps,
    dev_fns: DevFns,
    pipe_cache: std::cell::RefCell<Option<CachedPipe>>,
}

/// One cached pipeline set: everything the driver COMPILES (module +
/// layouts + pipeline + pool + set + command pool/buffer). Per-dispatch
/// work stays buffers + descriptor writes + re-record + submit.
struct CachedPipe {
    hash: u64,
    n_bindings: u32,
    module: VkShaderModule,
    set_layout: VkDescriptorSetLayout,
    pipe_layout: VkPipelineLayout,
    pipeline: VkPipeline,
    pool: VkDescriptorPool,
    set: VkDescriptorSet,
    cmd_pool: VkCommandPool,
    cmd: VkCommandBuffer,
}

#[derive(Clone, Copy)]
struct DevFns {
    create_buffer: unsafe extern "C" fn(
        VkDevice,
        *const VkBufferCreateInfo,
        *const c_void,
        *mut VkBuffer,
    ) -> VkResult,
    get_buffer_memory_requirements:
        unsafe extern "C" fn(VkDevice, VkBuffer, *mut VkMemoryReq) -> (),
    allocate_memory: unsafe extern "C" fn(
        VkDevice,
        *const VkMemoryAllocInfo,
        *const c_void,
        *mut VkDeviceMemory,
    ) -> VkResult,
    bind_buffer_memory: unsafe extern "C" fn(VkDevice, VkBuffer, VkDeviceMemory, u64) -> VkResult,
    map_memory:
        unsafe extern "C" fn(VkDevice, VkDeviceMemory, u64, u64, u32, *mut *mut c_void) -> VkResult,
    unmap_memory: unsafe extern "C" fn(VkDevice, VkDeviceMemory) -> (),
    free_memory: unsafe extern "C" fn(VkDevice, VkDeviceMemory, *const c_void) -> (),
    destroy_buffer: unsafe extern "C" fn(VkDevice, VkBuffer, *const c_void) -> (),
    create_descriptor_set_layout: unsafe extern "C" fn(
        VkDevice,
        *const VkSetLayoutCreateInfo,
        *const c_void,
        *mut VkDescriptorSetLayout,
    ) -> VkResult,
    destroy_descriptor_set_layout:
        unsafe extern "C" fn(VkDevice, VkDescriptorSetLayout, *const c_void) -> (),
    create_pipeline_layout: unsafe extern "C" fn(
        VkDevice,
        *const VkPipelineLayoutCreateInfo,
        *const c_void,
        *mut VkPipelineLayout,
    ) -> VkResult,
    destroy_pipeline_layout: unsafe extern "C" fn(VkDevice, VkPipelineLayout, *const c_void) -> (),
    create_shader_module: unsafe extern "C" fn(
        VkDevice,
        *const VkShaderModuleCreateInfo,
        *const c_void,
        *mut VkShaderModule,
    ) -> VkResult,
    destroy_shader_module: unsafe extern "C" fn(VkDevice, VkShaderModule, *const c_void) -> (),
    create_compute_pipelines: unsafe extern "C" fn(
        VkDevice,
        VkPipeline,
        u32,
        *const VkComputePipelineCreateInfo,
        *const c_void,
        *mut VkPipeline,
    ) -> VkResult,
    destroy_pipeline: unsafe extern "C" fn(VkDevice, VkPipeline, *const c_void) -> (),
    create_descriptor_pool: unsafe extern "C" fn(
        VkDevice,
        *const VkPoolCreateInfo,
        *const c_void,
        *mut VkDescriptorPool,
    ) -> VkResult,
    destroy_descriptor_pool: unsafe extern "C" fn(VkDevice, VkDescriptorPool, *const c_void) -> (),
    allocate_descriptor_sets:
        unsafe extern "C" fn(VkDevice, *const VkSetAllocInfo, *mut VkDescriptorSet) -> VkResult,
    update_descriptor_sets:
        unsafe extern "C" fn(VkDevice, u32, *const VkWriteSet, u32, *const c_void) -> (),
    create_command_pool: unsafe extern "C" fn(
        VkDevice,
        *const VkCmdPoolCreateInfo,
        *const c_void,
        *mut VkCommandPool,
    ) -> VkResult,
    destroy_command_pool: unsafe extern "C" fn(VkDevice, VkCommandPool, *const c_void) -> (),
    allocate_command_buffers:
        unsafe extern "C" fn(VkDevice, *const VkCmdAllocInfo, *mut VkCommandBuffer) -> VkResult,
    begin_command_buffer: unsafe extern "C" fn(VkCommandBuffer, *const VkCmdBeginInfo) -> VkResult,
    cmd_bind_pipeline: unsafe extern "C" fn(VkCommandBuffer, u32, VkPipeline) -> (),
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
    cmd_dispatch: unsafe extern "C" fn(VkCommandBuffer, u32, u32, u32) -> (),
    end_command_buffer: unsafe extern "C" fn(VkCommandBuffer) -> VkResult,
    reset_command_buffer: unsafe extern "C" fn(VkCommandBuffer, u32) -> VkResult,
    create_fence: unsafe extern "C" fn(
        VkDevice,
        *const VkFenceCreateInfo,
        *const c_void,
        *mut VkFence,
    ) -> VkResult,
    destroy_fence: unsafe extern "C" fn(VkDevice, VkFence, *const c_void) -> (),
    queue_submit: unsafe extern "C" fn(VkQueue, u32, *const VkSubmitInfo, VkFence) -> VkResult,
    wait_for_fences: unsafe extern "C" fn(VkDevice, u32, *const VkFence, u32, u64) -> VkResult,
    destroy_device: unsafe extern "C" fn(VkDevice, *const c_void) -> (),
}

impl ComputeRunner {
    pub fn new() -> Result<Self, String> {
        let vk = Vk::load()?;
        let (inst, phys, family) = pick_compute_device(&vk)?;
        let prio = [1.0f32];
        let qci = VkDeviceQueueCreateInfo {
            s_type: STYPE_DEVICE_QUEUE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            family_index: family,
            queue_count: 1,
            p_priorities: prio.as_ptr(),
        };
        let dci = VkDeviceCreateInfo {
            s_type: STYPE_DEVICE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            queue_create_info_count: 1,
            p_queue_create_infos: &qci,
            enabled_layer_count: 0,
            pp_enabled_layer_names: ptr::null(),
            enabled_extension_count: 0,
            pp_enabled_extension_names: ptr::null(),
            p_enabled_features: ptr::null(),
        };
        let mut dev: VkDevice = ptr::null_mut();
        let create_dev: unsafe extern "C" fn(
            VkPhysicalDevice,
            *const VkDeviceCreateInfo,
            *const c_void,
            *mut VkDevice,
        ) -> VkResult = ifn(&vk, inst, "vkCreateDevice");
        let destroy_inst: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
            ifn(&vk, inst, "vkDestroyInstance");
        let r = unsafe { create_dev(phys, &dci, ptr::null(), &mut dev) };
        if r != VK_SUCCESS {
            unsafe { destroy_inst(inst, ptr::null()) };
            return Err(format!("vulkan create-device failed: rc={r}"));
        }
        let mut queue: VkQueue = ptr::null_mut();
        // The queue is the one device command needed before `dev_fns`
        // exists, so it is resolved here rather than in the table below.
        let get_queue: unsafe extern "C" fn(VkDevice, u32, u32, *mut VkQueue) -> () =
            vk.dproc(inst, dev, "vkGetDeviceQueue");
        unsafe { get_queue(dev, family, 0, &mut queue) };
        let mut mem_props = VkMemoryProps {
            type_count: 0,
            types: [VkMemoryType {
                property_flags: 0,
                heap_index: 0,
            }; 32],
            heap_count: 0,
            heaps: [VkMemoryHeap {
                size: 0,
                flags: 0,
                _pad: 0,
            }; 16],
        };
        let get_mem_props: unsafe extern "C" fn(VkPhysicalDevice, *mut VkMemoryProps) -> () =
            ifn(&vk, inst, "vkGetPhysicalDeviceMemoryProperties");
        unsafe { get_mem_props(phys, &mut mem_props) };
        macro_rules! d {
            ($n:literal) => {
                vk.dproc(inst, dev, $n)
            };
        }
        let dev_fns = DevFns {
            create_buffer: d!("vkCreateBuffer"),
            get_buffer_memory_requirements: d!("vkGetBufferMemoryRequirements"),
            allocate_memory: d!("vkAllocateMemory"),
            bind_buffer_memory: d!("vkBindBufferMemory"),
            map_memory: d!("vkMapMemory"),
            unmap_memory: d!("vkUnmapMemory"),
            free_memory: d!("vkFreeMemory"),
            destroy_buffer: d!("vkDestroyBuffer"),
            create_descriptor_set_layout: d!("vkCreateDescriptorSetLayout"),
            destroy_descriptor_set_layout: d!("vkDestroyDescriptorSetLayout"),
            create_pipeline_layout: d!("vkCreatePipelineLayout"),
            destroy_pipeline_layout: d!("vkDestroyPipelineLayout"),
            create_shader_module: d!("vkCreateShaderModule"),
            destroy_shader_module: d!("vkDestroyShaderModule"),
            create_compute_pipelines: d!("vkCreateComputePipelines"),
            destroy_pipeline: d!("vkDestroyPipeline"),
            create_descriptor_pool: d!("vkCreateDescriptorPool"),
            destroy_descriptor_pool: d!("vkDestroyDescriptorPool"),
            allocate_descriptor_sets: d!("vkAllocateDescriptorSets"),
            update_descriptor_sets: d!("vkUpdateDescriptorSets"),
            create_command_pool: d!("vkCreateCommandPool"),
            destroy_command_pool: d!("vkDestroyCommandPool"),
            allocate_command_buffers: d!("vkAllocateCommandBuffers"),
            begin_command_buffer: d!("vkBeginCommandBuffer"),
            cmd_bind_pipeline: d!("vkCmdBindPipeline"),
            cmd_bind_descriptor_sets: d!("vkCmdBindDescriptorSets"),
            cmd_dispatch: d!("vkCmdDispatch"),
            end_command_buffer: d!("vkEndCommandBuffer"),
            reset_command_buffer: d!("vkResetCommandBuffer"),
            create_fence: d!("vkCreateFence"),
            destroy_fence: d!("vkDestroyFence"),
            queue_submit: d!("vkQueueSubmit"),
            wait_for_fences: d!("vkWaitForFences"),
            destroy_device: d!("vkDestroyDevice"),
        };
        Ok(ComputeRunner {
            vk,
            inst,
            dev,
            queue,
            family,
            mem_props,
            dev_fns,
            pipe_cache: std::cell::RefCell::new(None),
        })
    }

    fn mem_type(&self, bits: u32) -> Result<u32, String> {
        for i in 0..self.mem_props.type_count {
            let t = &self.mem_props.types[i as usize];
            if bits & (1 << i) != 0
                && t.property_flags & (MEM_HOST_VISIBLE | MEM_HOST_COHERENT)
                    == (MEM_HOST_VISIBLE | MEM_HOST_COHERENT)
            {
                return Ok(i);
            }
        }
        Err("no host-visible coherent memory type".to_string())
    }

    fn make_buffer(&self, bytes: u64) -> Result<(VkBuffer, VkDeviceMemory), String> {
        let f = &self.dev_fns;
        let bci = VkBufferCreateInfo {
            s_type: STYPE_BUFFER_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            size: bytes,
            usage: BUFFER_USAGE_STORAGE,
            sharing_mode: SHARING_EXCLUSIVE,
            queue_family_index_count: 0,
            p_queue_family_indices: ptr::null(),
        };
        let mut buf: VkBuffer = 0;
        vk_ok("create-buffer", unsafe {
            (f.create_buffer)(self.dev, &bci, ptr::null(), &mut buf)
        })?;
        let mut req = VkMemoryReq {
            size: 0,
            alignment: 0,
            type_bits: 0,
            _pad: 0,
        };
        unsafe { (f.get_buffer_memory_requirements)(self.dev, buf, &mut req) };
        let ai = VkMemoryAllocInfo {
            s_type: STYPE_MEMORY_ALLOCATE_INFO,
            p_next: ptr::null(),
            size: req.size,
            type_index: self.mem_type(req.type_bits)?,
            _pad: 0,
        };
        let mut mem: VkDeviceMemory = 0;
        let r = unsafe { (f.allocate_memory)(self.dev, &ai, ptr::null(), &mut mem) };
        if r != VK_SUCCESS {
            unsafe { (f.destroy_buffer)(self.dev, buf, ptr::null()) };
            return Err(format!("vulkan allocate-memory failed: rc={r}"));
        }
        vk_ok("bind-memory", unsafe {
            (f.bind_buffer_memory)(self.dev, buf, mem, 0)
        })?;
        Ok((buf, mem))
    }

    fn write_mem(&self, mem: VkDeviceMemory, data: &[i64]) -> Result<(), String> {
        let f = &self.dev_fns;
        let mut ptr: *mut c_void = ptr::null_mut();
        vk_ok("map-memory", unsafe {
            (f.map_memory)(self.dev, mem, 0, (data.len() * 8) as u64, 0, &mut ptr)
        })?;
        unsafe { std::ptr::copy_nonoverlapping(data.as_ptr(), ptr as *mut i64, data.len()) };
        unsafe { (f.unmap_memory)(self.dev, mem) };
        Ok(())
    }

    fn read_mem(&self, mem: VkDeviceMemory, n: usize) -> Result<Vec<i64>, String> {
        let f = &self.dev_fns;
        let mut ptr: *mut c_void = ptr::null_mut();
        vk_ok("map-memory", unsafe {
            (f.map_memory)(self.dev, mem, 0, (n * 8) as u64, 0, &mut ptr)
        })?;
        let mut out = vec![0i64; n];
        unsafe { std::ptr::copy_nonoverlapping(ptr as *const i64, out.as_mut_ptr(), n) };
        unsafe { (f.unmap_memory)(self.dev, mem) };
        Ok(out)
    }

    /// FNV-1a 64 over SPIR-V bytes: pipeline-cache key (no new deps).
    fn spv_hash(spv: &[u8]) -> u64 {
        let mut h: u64 = 0xcbf29ce484222325;
        for b in spv {
            h ^= *b as u64;
            h = h.wrapping_mul(0x100000001b3);
        }
        h
    }

    /// Ensure cached pipeline objects for this shader+layout. The driver
    /// COMPILE happens here, once per distinct (SPIR-V, binding count);
    /// a different shader evicts (destroys) the previous entry (v1
    /// single-entry limit — repeated alternating shapes recompile; the
    /// future host split sizes this per hot loop).
    fn ensure_pipe(&self, spv: &[u8], n_bindings: u32) -> Result<(), String> {
        let hash = Self::spv_hash(spv);
        if let Some(c) = self.pipe_cache.borrow().as_ref() {
            if c.hash == hash && c.n_bindings == n_bindings {
                return Ok(());
            }
        }
        self.evict_pipe();
        let f = &self.dev_fns;
        let mut bindings = Vec::with_capacity(n_bindings as usize);
        for b in 0..n_bindings {
            bindings.push(VkSetLayoutBinding {
                binding: b,
                descriptor_type: DESC_STORAGE_BUFFER,
                descriptor_count: 1,
                stage_flags: STAGE_COMPUTE,
                p_immutable_samplers: ptr::null(),
            });
        }
        let slci = VkSetLayoutCreateInfo {
            s_type: STYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            binding_count: n_bindings,
            p_bindings: bindings.as_ptr(),
        };
        let mut set_layout: VkDescriptorSetLayout = 0;
        vk_ok("set-layout", unsafe {
            (f.create_descriptor_set_layout)(self.dev, &slci, ptr::null(), &mut set_layout)
        })?;
        let plci = VkPipelineLayoutCreateInfo {
            s_type: STYPE_PIPELINE_LAYOUT_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            set_layout_count: 1,
            p_set_layouts: &set_layout,
            push_constant_range_count: 0,
            p_push_constant_ranges: ptr::null(),
        };
        let mut pipe_layout: VkPipelineLayout = 0;
        vk_ok("pipe-layout", unsafe {
            (f.create_pipeline_layout)(self.dev, &plci, ptr::null(), &mut pipe_layout)
        })?;
        let main = CString::new("main").unwrap();
        let smci = VkShaderModuleCreateInfo {
            s_type: STYPE_SHADER_MODULE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            code_size: spv.len(),
            p_code: spv.as_ptr() as *const u32,
        };
        let mut module: VkShaderModule = 0;
        vk_ok("shader-module", unsafe {
            (f.create_shader_module)(self.dev, &smci, ptr::null(), &mut module)
        })?;
        let stage = VkShaderStageInfo {
            s_type: 18, // VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO (vulkan_core.h)
            p_next: ptr::null(),
            flags: 0,
            stage: STAGE_COMPUTE,
            module,
            p_name: main.as_ptr(),
            p_specialization_info: ptr::null(),
        };
        let pci = VkComputePipelineCreateInfo {
            s_type: STYPE_COMPUTE_PIPELINE_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            stage,
            layout: pipe_layout,
            base_handle: 0,
            base_index: -1,
        };
        let mut pipeline: VkPipeline = 0;
        vk_ok("compute-pipeline", unsafe {
            (f.create_compute_pipelines)(self.dev, 0, 1, &pci, ptr::null(), &mut pipeline)
        })?;
        let pool_size = VkPoolSize {
            ty: DESC_STORAGE_BUFFER,
            count: n_bindings,
        };
        let poolci = VkPoolCreateInfo {
            s_type: STYPE_DESCRIPTOR_POOL_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            max_sets: 1,
            pool_size_count: 1,
            p_pool_sizes: &pool_size,
        };
        let mut pool: VkDescriptorPool = 0;
        vk_ok("desc-pool", unsafe {
            (f.create_descriptor_pool)(self.dev, &poolci, ptr::null(), &mut pool)
        })?;
        let alloc = VkSetAllocInfo {
            s_type: STYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            p_next: ptr::null(),
            pool,
            set_count: 1,
            p_set_layouts: &set_layout,
        };
        let mut set: VkDescriptorSet = 0;
        vk_ok("alloc-set", unsafe {
            (f.allocate_descriptor_sets)(self.dev, &alloc, &mut set)
        })?;
        let cpci = VkCmdPoolCreateInfo {
            s_type: STYPE_COMMAND_POOL_CREATE_INFO,
            p_next: ptr::null(),
            flags: 0,
            queue_family_index: self.queue_family(),
        };
        let mut cmd_pool: VkCommandPool = 0;
        vk_ok("cmd-pool", unsafe {
            (f.create_command_pool)(self.dev, &cpci, ptr::null(), &mut cmd_pool)
        })?;
        let cai = VkCmdAllocInfo {
            s_type: STYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            p_next: ptr::null(),
            pool: cmd_pool,
            level: CMD_LEVEL_PRIMARY,
            count: 1,
        };
        let mut cmd: VkCommandBuffer = ptr::null_mut();
        vk_ok("alloc-cmd", unsafe {
            (f.allocate_command_buffers)(self.dev, &cai, &mut cmd)
        })?;
        *self.pipe_cache.borrow_mut() = Some(CachedPipe {
            hash,
            n_bindings,
            module,
            set_layout,
            pipe_layout,
            pipeline,
            pool,
            set,
            cmd_pool,
            cmd,
        });
        Ok(())
    }

    /// Destroy the cached entry, if any (eviction + Drop).
    fn evict_pipe(&self) {
        let f = &self.dev_fns;
        if let Some(c) = self.pipe_cache.borrow_mut().take() {
            unsafe { (f.destroy_command_pool)(self.dev, c.cmd_pool, ptr::null()) };
            unsafe { (f.destroy_descriptor_pool)(self.dev, c.pool, ptr::null()) };
            unsafe { (f.destroy_pipeline)(self.dev, c.pipeline, ptr::null()) };
            unsafe { (f.destroy_shader_module)(self.dev, c.module, ptr::null()) };
            unsafe { (f.destroy_pipeline_layout)(self.dev, c.pipe_layout, ptr::null()) };
            unsafe { (f.destroy_descriptor_set_layout)(self.dev, c.set_layout, ptr::null()) };
        }
    }

    /// Dispatch `spv` in `groups` workgroups.
    ///
    /// Buffer contract (shared with the emitter): binding 0 is `in_data`
    /// IFF `in_data` is `Some` (externs present); output arrays follow in
    /// `out_lens` order from binding `in_data.is_some() as u32`. Returns
    /// one `Vec<i64>` per output. Buffers are per-call (sizes vary);
    /// pipeline objects come from the cache.
    pub fn run(
        &self,
        spv: &[u8],
        in_data: Option<&[i64]>,
        out_lens: &[usize],
        groups: u32,
    ) -> Result<Vec<Vec<i64>>, String> {
        if !spv.len().is_multiple_of(4) {
            return Err("SPIR-V length not a multiple of 4".to_string());
        }
        if out_lens.is_empty() {
            return Err("no output arrays".to_string());
        }
        if groups == 0 {
            return Err("zero workgroups (trips must be > 0)".to_string());
        }
        let f = &self.dev_fns;
        let n_bindings = out_lens.len() as u32 + if in_data.is_some() { 1 } else { 0 };
        self.ensure_pipe(spv, n_bindings)?;
        // Per-call buffers: [in?] + outs.
        let mut bufs: Vec<(VkBuffer, VkDeviceMemory)> = Vec::new();
        let mut infos: Vec<VkDescriptorBufferInfo> = Vec::new();
        if let Some(data) = in_data {
            let bytes = ((data.len().max(1)) * 8) as u64;
            let (b, m) = self.make_buffer(bytes)?;
            bufs.push((b, m));
            self.write_mem(m, &{
                let mut v = data.to_vec();
                if v.is_empty() {
                    v.push(0);
                }
                v
            })?;
            infos.push(VkDescriptorBufferInfo {
                buffer: b,
                offset: 0,
                range: bytes,
            });
        }
        for &len in out_lens {
            let bytes = (len.max(1) * 8) as u64;
            let (b, m) = self.make_buffer(bytes)?;
            bufs.push((b, m));
            self.write_mem(m, &vec![0i64; len.max(1)])?;
            infos.push(VkDescriptorBufferInfo {
                buffer: b,
                offset: 0,
                range: bytes,
            });
        }
        let result = (|| {
            let cache = self.pipe_cache.borrow();
            let c = cache.as_ref().ok_or("pipeline cache empty")?;
            let mut writes: Vec<VkWriteSet> = Vec::with_capacity(infos.len());
            for (i, info) in infos.iter().enumerate() {
                writes.push(VkWriteSet {
                    s_type: STYPE_WRITE_DESCRIPTOR_SET,
                    p_next: ptr::null(),
                    dst_set: c.set,
                    dst_binding: i as u32,
                    dst_array_element: 0,
                    descriptor_count: 1,
                    descriptor_type: DESC_STORAGE_BUFFER,
                    p_image_info: ptr::null(),
                    p_buffer_info: info as *const VkDescriptorBufferInfo,
                    p_texel_view: ptr::null(),
                });
            }
            unsafe {
                (f.update_descriptor_sets)(
                    self.dev,
                    writes.len() as u32,
                    writes.as_ptr(),
                    0,
                    ptr::null(),
                )
            };
            vk_ok("reset-cmd", unsafe { (f.reset_command_buffer)(c.cmd, 0) })?;
            let bi = VkCmdBeginInfo {
                s_type: STYPE_COMMAND_BUFFER_BEGIN_INFO,
                p_next: ptr::null(),
                flags: 1, // ONE_TIME_SUBMIT
                p_inheritance_info: ptr::null(),
            };
            vk_ok("begin-cmd", unsafe { (f.begin_command_buffer)(c.cmd, &bi) })?;
            unsafe { (f.cmd_bind_pipeline)(c.cmd, BIND_COMPUTE, c.pipeline) };
            unsafe {
                (f.cmd_bind_descriptor_sets)(
                    c.cmd,
                    BIND_COMPUTE,
                    c.pipe_layout,
                    0,
                    1,
                    &c.set,
                    0,
                    ptr::null(),
                )
            };
            unsafe { (f.cmd_dispatch)(c.cmd, groups, 1, 1) };
            vk_ok("end-cmd", unsafe { (f.end_command_buffer)(c.cmd) })?;
            let fci = VkFenceCreateInfo {
                s_type: STYPE_FENCE_CREATE_INFO,
                p_next: ptr::null(),
                flags: 0,
            };
            let mut fence: VkFence = 0;
            vk_ok("fence", unsafe {
                (f.create_fence)(self.dev, &fci, ptr::null(), &mut fence)
            })?;
            let si = VkSubmitInfo {
                s_type: STYPE_SUBMIT_INFO,
                p_next: ptr::null(),
                wait_count: 0,
                p_wait_sems: ptr::null(),
                p_wait_masks: ptr::null(),
                cmd_count: 1,
                p_cmds: &c.cmd,
                signal_count: 0,
                p_signal_sems: ptr::null(),
            };
            vk_ok("submit", unsafe {
                (f.queue_submit)(self.queue, 1, &si, fence)
            })?;
            // 30 s fence (lavapipe software rendering can be slow).
            vk_ok("wait-fence", unsafe {
                (f.wait_for_fences)(self.dev, 1, &fence, 1, 30_000_000_000)
            })?;
            unsafe { (f.destroy_fence)(self.dev, fence, ptr::null()) };
            drop(cache);
            let mut outs = Vec::with_capacity(out_lens.len());
            for (i, &len) in out_lens.iter().enumerate() {
                if len == 0 {
                    outs.push(Vec::new());
                    continue;
                }
                let idx = i + if in_data.is_some() { 1 } else { 0 };
                outs.push(self.read_mem(bufs[idx].1, len)?);
            }
            Ok(outs)
        })();
        for (b, m) in bufs {
            unsafe { (f.destroy_buffer)(self.dev, b, ptr::null()) };
            unsafe { (f.free_memory)(self.dev, m, ptr::null()) };
        }
        result
    }

    fn queue_family(&self) -> u32 {
        self.family
    }
}

impl Drop for ComputeRunner {
    fn drop(&mut self) {
        self.evict_pipe();
        unsafe { (self.dev_fns.destroy_device)(self.dev, ptr::null()) };
        let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
            ifn(&self.vk, self.inst, "vkDestroyInstance");
        unsafe { destroy(self.inst, ptr::null()) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// FFI layout contract: struct sizes must equal the C ABI
    /// (`vulkan_core.h`, verified with gcc `sizeof`). A wrong size here
    /// smashes the stack across the call boundary (the lavapipe SEGV
    /// during development was a doubled manual pad).
    #[test]
    fn struct_layouts_match_c_abi() {
        assert_eq!(std::mem::size_of::<VkMemoryProps>(), 520);
        assert_eq!(std::mem::size_of::<VkQueueFamilyProps>(), 24);
        assert_eq!(std::mem::size_of::<VkBufferCreateInfo>(), 56);
        assert_eq!(std::mem::size_of::<VkMemoryReq>(), 24);
        assert_eq!(std::mem::size_of::<VkMemoryAllocInfo>(), 32);
        assert_eq!(std::mem::size_of::<VkSetLayoutCreateInfo>(), 32);
        assert_eq!(std::mem::size_of::<VkPipelineLayoutCreateInfo>(), 48);
        assert_eq!(std::mem::size_of::<VkShaderStageInfo>(), 48);
        assert_eq!(std::mem::size_of::<VkComputePipelineCreateInfo>(), 96);
        assert_eq!(std::mem::size_of::<VkPoolCreateInfo>(), 40);
        assert_eq!(std::mem::size_of::<VkSetAllocInfo>(), 40);
        assert_eq!(std::mem::size_of::<VkWriteSet>(), 64);
        assert_eq!(std::mem::size_of::<VkCmdPoolCreateInfo>(), 24);
        assert_eq!(std::mem::size_of::<VkCmdAllocInfo>(), 32);
        assert_eq!(std::mem::size_of::<VkCmdBeginInfo>(), 32);
        assert_eq!(std::mem::size_of::<VkSubmitInfo>(), 72);
        assert_eq!(std::mem::size_of::<VkFenceCreateInfo>(), 24);
        assert_eq!(std::mem::size_of::<VkSemaphoreCreateInfo>(), 24);
    }

    #[test]
    fn loader_detects_lavapipe() {
        if Vk::load().is_err() {
            eprintln!("SKIP: no Vulkan loader");
            return;
        }
        // Lavapipe is software: detection must succeed on any box with
        // an ICD, without touching a real GPU.
        assert!(has_compute_device(), "loader present but no compute device");
    }
}
