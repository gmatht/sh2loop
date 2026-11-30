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
pub(crate) type VkResult = i32;
pub(crate) const VK_SUCCESS: VkResult = 0;

// ---- sType values (vulkan_core.h) -------------------------------------

const STYPE_APPLICATION_INFO: u32 = 0;
const STYPE_INSTANCE_CREATE_INFO: u32 = 1;
const STYPE_DEVICE_QUEUE_CREATE_INFO: u32 = 2;
const STYPE_DEVICE_CREATE_INFO: u32 = 3;
const STYPE_SUBMIT_INFO: u32 = 4;
const STYPE_MEMORY_ALLOCATE_INFO: u32 = 5;
const STYPE_FENCE_CREATE_INFO: u32 = 8;
const STYPE_BUFFER_CREATE_INFO: u32 = 12;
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
pub(crate) struct VkQueueFamilyProps {
    pub(crate) flags: u32,
    pub(crate) count: u32,
    _timestamp_bits: u32,
    _granularity: [u32; 3],
}

#[repr(C)]
pub(crate) struct VkDeviceQueueCreateInfo {
    s_type: u32,
    p_next: *const c_void,
    flags: u32,
    family_index: u32,
    queue_count: u32,
    p_priorities: *const f32,
}

#[repr(C)]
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
pub(crate) struct VkMemoryType {
    pub(crate) property_flags: u32,
    pub(crate) heap_index: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct VkMemoryHeap {
    pub(crate) size: u64,
    pub(crate) flags: u32,
    _pad: u32,
}

#[repr(C)]
pub(crate) struct VkMemoryProps {
    pub(crate) type_count: u32,
    pub(crate) types: [VkMemoryType; 32],
    pub(crate) heap_count: u32,
    pub(crate) heaps: [VkMemoryHeap; 16],
}

#[repr(C)]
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
pub(crate) struct VkSetLayoutBinding {
    pub(crate) binding: u32,
    pub(crate) descriptor_type: u32,
    pub(crate) descriptor_count: u32,
    pub(crate) stage_flags: u32,
    pub(crate) p_immutable_samplers: *const c_void,
}

#[repr(C)]
pub(crate) struct VkSetLayoutCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) binding_count: u32,
    pub(crate) p_bindings: *const VkSetLayoutBinding,
}

#[repr(C)]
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
pub(crate) struct VkPoolSize {
    pub(crate) ty: u32,
    pub(crate) count: u32,
}

#[repr(C)]
pub(crate) struct VkPoolCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) max_sets: u32,
    pub(crate) pool_size_count: u32,
    pub(crate) p_pool_sizes: *const VkPoolSize,
}

#[repr(C)]
pub(crate) struct VkSetAllocInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) pool: VkDescriptorPool,
    pub(crate) set_count: u32,
    pub(crate) p_set_layouts: *const VkDescriptorSetLayout,
}

#[repr(C)]
pub(crate) struct VkDescriptorBufferInfo {
    pub(crate) buffer: VkBuffer,
    pub(crate) offset: u64,
    pub(crate) range: u64,
}

#[repr(C)]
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
pub(crate) struct VkCmdPoolCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) queue_family_index: u32,
}

#[repr(C)]
pub(crate) struct VkCmdAllocInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) pool: VkCommandPool,
    pub(crate) level: u32,
    pub(crate) count: u32,
}

#[repr(C)]
pub(crate) struct VkCmdBeginInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
    pub(crate) p_inheritance_info: *const c_void,
}

#[repr(C)]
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
pub(crate) struct VkFenceCreateInfo {
    pub(crate) s_type: u32,
    pub(crate) p_next: *const c_void,
    pub(crate) flags: u32,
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

impl Vk {
    /// dlopen the loader. Err on any failure (callers degrade to CPU).
    pub fn load() -> Result<Self, String> {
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
pub(crate) struct OpenDevice {
    pub(crate) vk: Vk, // NOTE: Vk has a Drop (dlclose) — OpenDevice must NEVER grow one (see destroy_instance)
    pub(crate) inst: VkInstance,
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

/// Open the first device whose queue family carries `want_bits`
/// (`QUEUE_GRAPHICS_BIT` covers compute on every real ICD; lavapipe
/// exposes both on family 0). Queue creation asks for exactly the
/// bits wanted, so the family is sufficient for the caller's use.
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
    if let Some((_, s)) = device_description(vk, inst, dev) {
        if let Ok(mut g) = DEVICE_SUMMARY.lock() {
            *g = Some(s);
        }
    }
}

/// Selection rank for a `VkPhysicalDeviceType`. A 3D game wants the discrete
/// card when the box has one: enumeration order is the loader's business and
/// put the Intel iGPU first on this machine, so "first device with a graphics
/// queue" silently meant "never the RTX 2070" — even though the diagnostics
/// claimed a discrete-Nvidia preference. Software rasterizers rank last: they
/// are for correctness runs, and the parity gate refuses their frames.
fn device_rank(kind: u32) -> u8 {
    match kind {
        2 => 4, // DISCRETE_GPU
        3 => 3, // VIRTUAL_GPU
        1 => 2, // INTEGRATED_GPU
        0 => 1, // OTHER
        _ => 0, // CPU_GPU (llvmpipe/lavapipe) and anything unknown
    }
}

/// `(deviceType, one-line description)`; `None` when the properties symbol is
/// missing (never on a real loader — core Vulkan 1.0).
fn device_description(vk: &Vk, inst: VkInstance, dev: VkPhysicalDevice) -> Option<(u32, String)> {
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
    let name = String::from_utf8_lossy(&raw[20..20 + end]).to_string();
    let (api, driver, vendor, device, kind) = (at(0), at(4), at(8), at(12), at(16));
    let kind_name = match kind {
        1 => "integrated",
        2 => "discrete",
        3 => "virtual",
        4 => "CPU/software",
        _ => "other",
    };
    Some((
        kind,
        format!(
            "\"{}\" type={} vendor=0x{:04x} device=0x{:04x} api={}.{}.{} driver=0x{:08x}",
            name,
            kind_name,
            vendor & 0xFFFF,
            device,
            api >> 22,
            (api >> 12) & 0x3FF,
            api & 0xFFF,
            driver
        ),
    ))
}

fn pick_queue_device(
    vk: &Vk,
    want_bits: u32,
    want_name: &str,
) -> Result<(VkInstance, VkPhysicalDevice, u32), String> {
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
        enabled_extension_count: 0,
        pp_enabled_extension_names: ptr::null(),
    };
    let mut inst: VkInstance = ptr::null_mut();
    vk_ok(
        "create-instance",
        vk.vkCreateInstance(&ci, ptr::null(), &mut inst),
    )?;
    let enum_devs: unsafe extern "C" fn(VkInstance, *mut u32, *mut VkPhysicalDevice) -> VkResult =
        ifn(vk, inst, "vkEnumeratePhysicalDevices");
    let qfam_props: unsafe extern "C" fn(
        VkPhysicalDevice,
        *mut u32,
        *mut VkQueueFamilyProps,
    ) -> () = ifn(vk, inst, "vkGetPhysicalDeviceQueueFamilyProperties");
    let destroy: unsafe extern "C" fn(VkInstance, *const c_void) -> () =
        ifn(vk, inst, "vkDestroyInstance");
    let result = (|| {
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
        // Rank every candidate and take the best instead of the first: see
        // device_rank. Ties keep enumeration order (strictly greater wins).
        let mut best: Option<(u8, VkPhysicalDevice, u32)> = None;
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
            let fam = fams
                .iter()
                .position(|f| f.flags & want_bits == want_bits && f.count > 0);
            let Some(fam) = fam else { continue };
            let r = device_description(vk, inst, d)
                .map(|(kind, _)| device_rank(kind))
                .unwrap_or(0);
            if best.map_or(true, |(br, _, _)| r > br) {
                best = Some((r, d, fam as u32));
            }
        }
        if let Some((_, d, fam)) = best {
            record_device_summary(vk, inst, d);
            return Ok((inst, d, fam));
        }
        Err(format!("no {want_name} queue"))
    })();
    if result.is_err() {
        unsafe { destroy(inst, ptr::null()) };
    }
    result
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
