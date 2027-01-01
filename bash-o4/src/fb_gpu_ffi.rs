//! C-ABI FFI for the fb0 Vulkan host path (Phase 2).
//!
//! Loaded by the compiled C runtime (`fbdev.c`, materialized from
//! `sh2perl/runtime/`) via dlopen when GPU dispatch is explicitly enabled.
//! Default/`--cpu-only` paths never require this library. Every entry
//! point is capability-checked and fails closed (returns an error / CPU
//! fallback signal) — never guesses, never silently narrows precision.
//!
//! The compiled C binary links `fbdev.c`; the Vulkan host is Rust
//! (`fb_draw`/`vkffi`/`fb_frag`). This C-ABI boundary is the Phase 2
//! unblocker for driving that host from the standalone runtime.

use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use std::sync::Mutex;

use crate::fb_draw::{PushConstants, RasterRunner};
use crate::vkffi;

/// Deterministic embedded SPIR-V (runtime path): precompiled from the canonical
/// fb_frag GLSL sources (raw `glslangValidator -V`, see src/fb_spv/manifest.json),
/// content-hashed and committed. No runtime compiler/temp dir — stable, cached in
/// the binary. Refuse > guess if loading fails (impossible for embedded bytes).
mod fb_spv {
    pub const BLOCKS_VERT: &[u8] = include_bytes!("fb_spv/blocks.vert.spv");
    pub const BLOCKS_FRAG: &[u8] = include_bytes!("fb_spv/blocks.frag.spv");
    pub const OVERLAY_VERT: &[u8] = include_bytes!("fb_spv/overlay.vert.spv");
    pub const OVERLAY_FRAG: &[u8] = include_bytes!("fb_spv/overlay.frag.spv");
    pub const COMPOSITE_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/composite.vert.spv"));
    pub const COMPOSITE_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/composite.frag.spv"));
    pub const TRIS_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/tris.vert.spv"));
    pub const TRIS_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/tris.frag.spv"));
    /// Full-oracle vertex program as hardware triangles (parity path).
    #[allow(dead_code)]
    pub const ORACLEBLOCKS_VERT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/oracleblocks.vert.spv"));
    #[allow(dead_code)]
    pub const ORACLEBLOCKS_GEOM: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/oracleclip.geom.spv"));
    #[allow(dead_code)]
    pub const ORACLEBLOCKS_FRAG: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/oracleblocks.frag.spv"));
}

struct GpuState {
    /// Which game texture slots are textured (1 byte/slot; 0 = flat).
    /// Empty = no mask received yet: every slot keeps its record tx
    /// (the pre-mask behaviour). Set by bash_o4_fb_gpu_upload_texused.
    texused: Vec<u8>,
    runner: RasterRunner,
    width: u32,
    height: u32,
    atlas_img: u64,
    atlas_mem: u64,
    atlas_view: u64,
    // Deterministic embedded SPIR-V (cached in binary; no runtime compile).
    #[allow(dead_code)]
    bv: &'static [u8],
    #[allow(dead_code)]
    bf: &'static [u8],
    #[allow(dead_code)]
    ov: &'static [u8],
    #[allow(dead_code)]
    of_: &'static [u8],
    last_err: CString,
    /// Optional X11 window for WSI swapchain present (SH2_FB_WSI=1).
    wsi_display: *mut c_void,
    wsi_window: u64,
}

static ERR: Mutex<Option<CString>> = Mutex::new(None);

fn set_err(msg: impl Into<String>) {
    let s = msg.into();
    if let Ok(mut g) = ERR.lock() {
        *g = CString::new(s.replace('\0', "")).ok();
    }
}

fn state_err(st: &mut GpuState, msg: impl Into<String>) {
    let s = msg.into();
    st.last_err = CString::new(s.replace('\0', "")).unwrap_or_else(|_| CString::new("gpu error").unwrap());
}

/// 1 if a Vulkan GRAPHICS-capable device is detectable (runtime capability
/// probe for the fb0 raster path), else 0. Cheap probe; no runner created.
/// Veto (refuse > guess) => caller takes the exact CPU path.
#[no_mangle]
pub extern "C" fn bash_o4_fb_gpu_available() -> c_int {
    if vkffi::has_graphics_device() { 1 } else { 0 }
}

/// Copy the last error string into `buf` (NUL-terminated, truncated). Returns
/// bytes written excluding NUL, or 0 if none.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_last_error(buf: *mut c_char, len: usize) -> c_int {
    if buf.is_null() || len == 0 {
        return 0;
    }
    let msg = ERR.lock().ok().and_then(|g| g.clone());
    let bytes = msg.as_ref().map(|c| c.as_bytes()).unwrap_or(b"");
    let n = bytes.len().min(len.saturating_sub(1));
    ptr::copy_nonoverlapping(bytes.as_ptr(), buf as *mut u8, n);
    *buf.add(n) = 0;
    n as c_int
}

/// Copy the name of the device the last successful open picked into `buf`
/// (NUL-terminated, truncated): `"NVIDIA GeForce ..." type=discrete ...` or
/// `"llvmpipe (LLVM ...)" type=CPU/software ...`, plus vendor/device ids and
/// the driver version. The C firewall prints it on every refusal, because a
/// refused frame means different things on a GPU and on the software ICD.
/// Returns bytes written excluding NUL, or 0 when nothing has opened yet —
/// an absence the caller must report as unknown, never guess.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_device_name(buf: *mut c_char, len: usize) -> c_int {
    if buf.is_null() || len == 0 {
        return 0;
    }
    let msg = vkffi::device_summary();
    let bytes = msg.as_bytes();
    let n = bytes.len().min(len.saturating_sub(1));
    ptr::copy_nonoverlapping(bytes.as_ptr(), buf as *mut u8, n);
    *buf.add(n) = 0;
    n as c_int
}

fn embedded_shaders() -> (&'static [u8], &'static [u8], &'static [u8], &'static [u8]) {
    (fb_spv::BLOCKS_VERT, fb_spv::BLOCKS_FRAG, fb_spv::OVERLAY_VERT, fb_spv::OVERLAY_FRAG)
}

/// Precompiled fb_proof SPIR-V, same blobs the live gpu-ffi path already uses.
pub fn fb_proof_builtin_spv() -> (Vec<u8>, Vec<u8>, Vec<u8>, Vec<u8>) {
    let (bv, bf, ov, of_) = embedded_shaders();
    (bv.to_vec(), bf.to_vec(), ov.to_vec(), of_.to_vec())
}

/// The host quad the generated stage pair draws, as the bridge sees it.
/// `stage_ref` derives the pair's CPU reference from these same numbers,
/// so the reference and the dispatch cannot describe different quads.
pub(crate) const STAGE_QUAD_POS: [[f64; 2]; 4] = [
    [-1.0, -1.0],
    [1.0, -1.0],
    [1.0, 1.0],
    [-1.0, 1.0],
];
pub(crate) const STAGE_QUAD_UV: [[f64; 2]; 4] = [
    [0.0, 0.0],
    [1.0, 0.0],
    [1.0, 1.0],
    [0.0, 1.0],
];
pub(crate) const STAGE_QUAD_SHADE: f64 = 1.0;
pub(crate) const STAGE_QUAD_UNIFORM_OBJ_POS: f64 = 0.0;
pub(crate) const STAGE_QUAD_UNIFORM_SCALE: f64 = 1.0;
pub(crate) const STAGE_QUAD_UNIFORM_BLOCK_COLOR: f64 = 1.0;

pub(crate) const GREY_ATLAS_BLOB: &[u8] = &{
    // const-folded at compile time from generated FB_PROG_* params.
    use crate::fb_program_gen as p;
    const N: usize = (p::FB_PROG_ATLAS_LAYERS as usize)
        * (p::FB_PROG_ATLAS_SIZE as usize)
        * (p::FB_PROG_ATLAS_SIZE as usize)
        * 4;
    let mut out = [0u8; N];
    let mut i = 0usize;
    while i < N {
        let layer = i / ((p::FB_PROG_ATLAS_SIZE as usize) * (p::FB_PROG_ATLAS_SIZE as usize) * 4);
        let crack = p::FB_PROG_CRACK_SLOT as usize;
        let (r, g, b, a) = if layer == crack {
            (p::FB_PROG_ATLAS_CRACK_R, p::FB_PROG_ATLAS_CRACK_G,
             p::FB_PROG_ATLAS_CRACK_B, p::FB_PROG_ATLAS_CRACK_A)
        } else {
            (p::FB_PROG_ATLAS_WHITE_R, p::FB_PROG_ATLAS_WHITE_G,
             p::FB_PROG_ATLAS_WHITE_B, p::FB_PROG_ATLAS_WHITE_A)
        };
        out[i] = r as u8;
        out[i + 1] = g as u8;
        out[i + 2] = b as u8;
        out[i + 3] = a as u8;
        i += 4;
    }
    out
};

pub(crate) fn grey_atlas() -> (Vec<u8>, u32, u32) {
    use crate::fb_program_gen as p;
    let nlayers = p::FB_PROG_ATLAS_LAYERS as u32;
    let size = p::FB_PROG_ATLAS_SIZE as u32;
    (GREY_ATLAS_BLOB.to_vec(), nlayers, size)
}

/// Deterministic proof atlas: grey (tint identity) + crack layer.
/// Pixel values/metadata are GENERATED from MIMEcroft_fb.sh (fb_program_gen).
pub(crate) fn proof_atlas_grey() -> (Vec<u8>, u32, u32) {
    use crate::fb_program_gen as p;
    let nlayers = p::FB_PROG_ATLAS_LAYERS as u32;
    let size = p::FB_PROG_ATLAS_SIZE as u32;
    let crack = p::FB_PROG_CRACK_SLOT as u32;
    let mut atlas = Vec::with_capacity((nlayers * size * size * 4) as usize);
    for layer in 0..nlayers {
        for _ in 0..(size * size) {
            if layer == crack {
                atlas.extend_from_slice(&[
                    p::FB_PROG_ATLAS_CRACK_R as u8, p::FB_PROG_ATLAS_CRACK_G as u8,
                    p::FB_PROG_ATLAS_CRACK_B as u8, p::FB_PROG_ATLAS_CRACK_A as u8,
                ]);
            } else {
                atlas.extend_from_slice(&[
                    p::FB_PROG_ATLAS_GREY_R as u8, p::FB_PROG_ATLAS_GREY_G as u8,
                    p::FB_PROG_ATLAS_GREY_B as u8, p::FB_PROG_ATLAS_GREY_A as u8,
                ]);
            }
        }
    }
    (atlas, nlayers, size)
}

/// Open a GPU raster runner for `w`×`h`. Returns an opaque handle or null on
/// failure (capability/init/SPIR-V error). Default atlas + compiled shaders are
/// installed; callers may draw then read back BGRX.
#[no_mangle]
pub extern "C" fn bash_o4_fb_gpu_open(w: c_int, h: c_int) -> *mut c_void {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<*mut c_void, String> {
        if !(1..=8192).contains(&w) || !(1..=8192).contains(&h) {
            return Err(format!("gpu open: invalid size {w}x{h}"));
        }
        if !vkffi::has_graphics_device() {
            return Err("runtime capability veto: no Vulkan graphics device/queue (fb0 raster needs graphics)".to_string());
        }
        let (bv, bf, ov, of_) = embedded_shaders();
        let mut runner = RasterRunner::new(w as u32, h as u32)?;
        let (atlas, nlayers, size) = grey_atlas();
        let (atlas_img, atlas_mem, atlas_view) = runner.upload_atlas(&atlas, nlayers, size)?;
        let st = Box::new(GpuState {
            texused: Vec::new(),
            runner,
            width: w as u32,
            height: h as u32,
            atlas_img: atlas_img as u64,
            atlas_mem: atlas_mem as u64,
            atlas_view: atlas_view as u64,
            bv,
            bf,
            ov,
            of_,
            last_err: CString::new("").unwrap(),
            wsi_display: ptr::null_mut(),
            wsi_window: 0,
        });
        Ok(Box::into_raw(st) as *mut c_void)
    }));
    match res {
        Ok(Ok(p)) => p,
        Ok(Err(e)) => {
            set_err(e);
            ptr::null_mut()
        }
        Err(_) => {
            set_err("gpu open panicked");
            ptr::null_mut()
        }
    }
}

/// Open a Vulkan device+runner for WSI present to an X11 window. On any
/// failure returns null and records a reason (caller falls back to offscreen).
#[no_mangle]
pub extern "C" fn bash_o4_fb_gpu_open_wsi(
    w: c_int,
    h: c_int,
    display: *mut c_void,
    window: u64,
) -> *mut c_void {
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<*mut c_void, String> {
        if !(1..=8192).contains(&w) || !(1..=8192).contains(&h) {
            return Err(format!("gpu open: invalid size {w}x{h}"));
        }
        if display.is_null() || window == 0 {
            return Err("gpu open_wsi: null display/window".to_string());
        }
        let (vk, inst) = vkffi::create_xlib_wsi_instance()?;
        let probe_surface = vkffi::create_xlib_surface(&vk, inst, display, window)?;
        let od = match vkffi::open_queue_device_for_xlib_wsi(vk, inst, probe_surface) {
            Ok(v) => v,
            Err(e) => {
                // vk+inst already destroyed by helper; probe_surface leaked (minor, error path)
                return Err(e);
            }
        };
        // probe surface no longer needed; init_wsi_xlib will create the real one.
        vkffi::destroy_surface(&od.vk, od.inst, probe_surface);
        let (bv, bf, ov, of_) = embedded_shaders();
        let mut runner = RasterRunner::new_with_device(w as u32, h as u32, od)?;
        let (atlas, nlayers, size) = grey_atlas();
        let (atlas_img, atlas_mem, atlas_view) = runner.upload_atlas(&atlas, nlayers, size)?;
        // store surface; init swapchain on the runner (uses same instance/device)
        let mut st = Box::new(GpuState {
            texused: Vec::new(),
            runner,
            width: w as u32,
            height: h as u32,
            atlas_img: atlas_img as u64,
            atlas_mem: atlas_mem as u64,
            atlas_view: atlas_view as u64,
            bv,
            bf,
            ov,
            of_,
            last_err: CString::new("").unwrap(),
            wsi_display: display,
            wsi_window: window,
        });
        // Try to initialize swapchain; on failure keep handle but WSI inactive.
        if let Err(e) = st.runner.init_wsi_xlib(display, window) {
            let msg = format!("WSI init failed: {e}");
            eprintln!("fb_gpu: {msg}");
            set_err(msg.clone());
            st.last_err = CString::new(msg).unwrap_or_else(|_| CString::new("WSI init failed").unwrap());
        }
        Ok(Box::into_raw(st) as *mut c_void)
    }));
    match res {
        Ok(Ok(p)) => p,
        Ok(Err(e)) => { set_err(e); std::ptr::null_mut() }
        Err(_) => { set_err("open_wsi panicked".to_string()); std::ptr::null_mut() }
    }
}

/// Close a handle returned by `bash_o4_fb_gpu_open`. Null is a no-op.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_close(handle: *mut c_void) {
    if handle.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        drop(Box::from_raw(handle as *mut GpuState));
    }));
}

/// Provide the X11 window target for opt-in WSI swapchain present.
/// `display` is the Xlib Display* (void*), `window` is the X11 Window (XID).
/// Stores handles on state and, when `SH2_FB_WSI=1`, attempts swapchain init.
/// Returns 0 on success (WSI active or stored for later), nonzero if WSI was
/// requested but init failed (a diagnostic is recorded; offscreen path remains
/// usable as fallback).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_set_wsi_window(
    handle: *mut c_void,
    display: *mut c_void,
    window: u64,
) -> c_int {
    if handle.is_null() {
        set_err("set_wsi_window: null handle");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        st.wsi_display = display;
        st.wsi_window = window;
        let want = std::env::var("SH2_FB_WSI").map(|v| v == "1").unwrap_or(false);
        if !want {
            // Handles stored; init deferred until SH2_FB_WSI=1 is observed.
            return Ok(());
        }
        st.runner.init_wsi_xlib(display, window)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            // Fallback: keep offscreen path alive, but record diagnostic.
            let msg = format!("WSI init failed (falling back to offscreen readback): {e}");
            if !handle.is_null() {
                let st = &mut *(handle as *mut GpuState);
                state_err(st, msg.clone());
            }
            set_err(msg);
            -1
        }
        Err(_) => {
            set_err("set_wsi_window panicked");
            -1
        }
    }
}

/// Present the current frame via WSI swapchain (opt-in, SH2_FB_WSI=1).
/// Ends/submits the frame and presents. Returns 0 on success, nonzero on
/// failure (caller should fall back to readback+fbwin_present path).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_wsi_present(handle: *mut c_void) -> c_int {
    if handle.is_null() {
        set_err("wsi_present: null handle");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        st.runner.present_wsi()
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            let st = &mut *(handle as *mut GpuState);
            state_err(st, e.clone());
            set_err(e);
            -1
        }
        Err(_) => {
            set_err("wsi_present panicked");
            -1
        }
    }
}

/// Upload CPU-composited BGRX pixels into the GPU color image (for WSI present).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_upload_bgrx(
    handle: *mut c_void,
    src: *const u8,
    len: usize,
) -> c_int {
    if handle.is_null() || src.is_null() { set_err("upload_bgrx: null"); return -1; }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let bytes = std::slice::from_raw_parts(src, len);
        st.runner.upload_bgrx_to_color(bytes)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(&e); -1 }
        Err(_) => { set_err("upload_bgrx panicked"); -1 }
    }
}

/// 1 if WSI swapchain present is active on this handle, else 0.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_wsi_active(handle: *mut c_void) -> c_int {
    if handle.is_null() {
        return 0;
    }
    let res = catch_unwind(AssertUnwindSafe(|| {
        let st = &mut *(handle as *mut GpuState);
        if st.runner.wsi_active() { 1 } else { 0 }
    }));
    match res { Ok(v) => v, Err(_) => 0 }
}

/// One pass over the read-back RGBA frame: mirror both axes (undoing the
/// point reflection `reflect_scene` applied) and write BGRX directly into the
/// caller's buffer. This used to be TWO per-pixel loops with a full-size
/// temporary between them; at 640x480 and above that conversion, not the
/// GPU work, dominated the frame time the FPS probe measured.
unsafe fn write_bgrx(rgba: &[u8], out: *mut u8, w: usize, h: usize) {
    // One shared implementation with the batched path, so the per-draw and
    // batched frames produce byte-identical output.
    let n = w * h * 4;
    let dst = std::slice::from_raw_parts_mut(out, n);
    crate::fb_draw::RasterRunner::rgba_to_bgrx_mirrored(rgba, dst, w, h);
}

fn mk_push(
    cam_x: f32, cam_y: f32, cam_z: f32, cos_yaw: f32, sin_yaw: f32, shift: f32,
    view_w: f32, view_h: f32, flags: u32,
) -> PushConstants {
    PushConstants {
        cam0: [cam_x, cam_y, cam_z, cos_yaw],
        cam1: [sin_yaw, shift, view_w, view_h],
        cfg: [flags as i32, 0, 0, 0],
    }
}

/// Upload/replace the atlas (real texture data). `rgba` is RGBA8 bytes,
/// length must be `nlayers*size*size*4`. Stable layer mapping: slot == layer,
/// crack is layer FB_PROG_CRACK_SLOT. Uniform `size` across layers.
/// Returns 0 on success, nonzero on error (caller keeps prior atlas / falls back).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_upload_atlas(
    handle: *mut c_void, rgba: *const u8, rgba_len: usize, nlayers: u32, size: u32,
) -> c_int {
    if handle.is_null() || rgba.is_null() {
        set_err("upload_atlas: null");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let want = (nlayers as usize) * (size as usize) * (size as usize) * 4;
        if rgba_len != want {
            return Err(format!("upload_atlas: len {rgba_len} != {nlayers}x{size}x{size}x4={want}"));
        }
        if !(1..=10_000).contains(&nlayers) || !(1..=256).contains(&size) {
            return Err(format!("upload_atlas: bad nlayers/size {nlayers}/{size}"));
        }
        let bytes = std::slice::from_raw_parts(rgba, want);
        let st = &mut *(handle as *mut GpuState);
        let (img, mem, view) = st.runner.upload_atlas(bytes, nlayers, size)?;
        let old_img = st.atlas_img;
        let old_mem = st.atlas_mem;
        let old_view = st.atlas_view;
        st.atlas_img = img as u64;
        st.atlas_mem = mem as u64;
        st.atlas_view = view as u64;
        st.runner.release_atlas(old_img as _, old_mem as _, old_view as _);
        Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            let st = &mut *(handle as *mut GpuState);
            state_err(st, e.clone());
            set_err(e);
            -1
        }
        Err(_) => { set_err("upload_atlas panicked"); -1 }
    }
}

/// Which game slots carry a texture (1 byte/slot, 0 = flat). The CPU
/// draws a slot with no texture FLAT (tint*shade, 0..255 scale); the
/// blocks stage takes the same branch when the draw rewrites such a
/// record's tx to -1 (see apply_texused_mask). Without the mask the
/// stage samples the neutral-128 layer and lands at ~half brightness.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_upload_texused(
    handle: *mut c_void, mask: *const u8, mask_len: u32,
) -> c_int {
    if handle.is_null() || mask.is_null() || mask_len == 0 {
        set_err("upload_texused: null/empty");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        st.texused = unsafe { std::slice::from_raw_parts(mask, mask_len as usize) }.to_vec();
        Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(e); -1 }
        Err(_) => { set_err("upload_texused panicked"); -1 }
    }
}

/// Rewrite tx=-1 on records whose slot has no texture, so the blocks
/// fragment stage takes its flat branch (fbdev.c tri_shaded's
/// else-path). Empty mask = no information: records pass through
/// unchanged (an older C runtime staged no mask).
fn apply_texused_mask(records: &mut [f32], mask: &[u8]) {
    // JS oracle: tex index 0 / unknown samples a 1x1 WHITE texture (not
    // the flat-tint path). Keep tx as-is so the shader samples the atlas
    // layer; unused atlas layers are uploaded as white (see fbdev atlas
    // and grey_atlas) so the result matches JS texture2D(white)*vColor.
    let _ = (records, mask);
}

/// Parse `fb_blocks` text payload (11 whitespace-separated fields per line:
/// x y z sx sy sz r g b tx dam) into packed CubeRec words (12 f32 each:
/// x,y,z,sx, sy,sz,r,g, b,tx,dam,pad). Render-time verdict: malformed lines
/// are refused (caller must CPU-fallback the frame) rather than guessed.
///
/// UNITS: the payload's scale is in WORLD UNITS (1 = a full block); the
/// vertex stage takes MILLI (`corner.x * sc.x / 1000000.0`, matching
/// `usc_*`). fbdev converts once, at the same boundary —
/// `draw_cube(v[0], v[1], v[2], v[3] * 1000.0, …)` in fbdev.c — and this
/// parser must do the same. It did not, so every payload drawn through
/// the GPU path was 1000x too small: the second witness (scale 1) rendered
/// ZERO pixels on the GPU while the CPU drew its cubes, which is what the
/// parity gate was reporting.
fn parse_blocks_payload(payload: *const c_char) -> Result<Vec<f32>, String> {
    if payload.is_null() {
        return Err("blocks payload null".to_string());
    }
    let s = unsafe { CStr::from_ptr(payload) }
        .to_str()
        .map_err(|_| "blocks payload not utf-8".to_string())?;
    let mut out: Vec<f32> = Vec::new();
    for (ln, line) in s.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let mut it = line.split_whitespace();
        let mut v = [0f64; 11];
        let mut n = 0usize;
        for slot in &mut v {
            let Some(tok) = it.next() else { break };
            *slot = tok
                .parse::<f64>()
                .map_err(|e| format!("blocks line {ln}: bad field {tok:?}: {e}"))?;
            n += 1;
        }
        if n != 11 || it.next().is_some() {
            return Err(format!("blocks line {ln}: expected 11 fields, got !=11"));
        }
        // CubeRec (12 f32): (x,y,z,sx)(sy,sz,r,g)(b,tx,dam,pad)
        // scale world units -> milli, exactly as fbdev.c's fb_blocks does.
        out.push(v[0] as f32); out.push(v[1] as f32); out.push(v[2] as f32);
        out.push((v[3] * 1000.0) as f32);
        out.push((v[4] * 1000.0) as f32); out.push((v[5] * 1000.0) as f32);
        // TINT QUANTIZATION ON THE HOST, IN DOUBLE — exactly draw_cube's
        // (int)(t*255+0.5) clamp. The fragment stage re-derives that int
        // from the stored float as int(t*255.0+0.5); from a bare f32 tint
        // (0.7 -> 0.699999988) a fused multiply-add gives 178 where the
        // CPU's double gives 179, and the bridge then lands one unit low
        // on every texel at the boundary (the (0,0,-1) wall class).
        // Storing q/255 makes the shader's quantization return q for
        // every q under either evaluation.
        // JS oracle tint space is MILLI trunc of the f64 payload value
        // (ublk = int(uBlockColor*1000) in the vertex shader), NOT the
        // CPU device's 0..255 rounding. Store milli/1000; the fragment
        // stage recovers the milli int with +0.5 (f32 milli/1000*1000
        // error is far below 0.5). Measured: q255 storage gave 239 for
        // tint 0.24 where JS computes 240.
        fn qmilli(t: f64) -> f32 {
            let m = (t * 1000.0) as i32;
            (m.clamp(0, 1000) as f32) / 1000.0
        }
        out.push(qmilli(v[6])); out.push(qmilli(v[7]));
        out.push(qmilli(v[8]));
        // TEXTURE SLOT: the record's own, field 9 of the payload (`tx`).
        // It used to be pinned to 0, the identity layer of grey_atlas(),
        // because that was the only atlas and fbdev.c's block rasterizer
        // never applied a texture: passing the crack slot there sampled it and
        // tinted the frame (measured: 577k pixels, max_abs=497, refused by
        // the parity gate). Both sides texture now — the host uploads the
        // game's atlas (bash_o4_fb_gpu_upload_atlas) and fbdev.c samples
        // T_tex — so the slot has to travel, or every face samples the
        // identity layer and the GPU frame is the flat one again.
        out.push(v[9] as f32);
        out.push(v[10] as f32); out.push(0.0f32);
    }
    Ok(out)
}

/// Parse a tris payload the same way fbdev.c's tris_fill does: read
/// 28 signed decimal int64 fields per record from the byte stream.
/// This keeps the GPU's flat stream aligned with the CPU's, so tri
/// indices match.
///
/// C rules (from tris_fill):
/// - skip leading space/tab/CR/LF between records
/// - read with strtoll(base 10): optional sign, decimal digits; a
///   non-number character stops the field (so "12abc" yields 12)
/// - after each field skip only spaces/tabs; a newline/CR/end ends the
///   record scan
/// - accept a record only when exactly 28 fields were read; otherwise
///   skip to end of line and count the record as bad
/// - a good record does NOT consume the rest of the line, so records
///   may be packed on one line
/// - on overflow, strtoll clamps to LLONG_MIN/LLONG_MAX; this parser
///   does the same
/// - empty payload or no valid record => empty output (CPU draws nothing)
fn parse_tris_payload(text: &str) -> Vec<u8> {
    fn parse_i64_at(s: &[u8], mut i: usize) -> Option<(i64, usize)> {
        if i >= s.len() { return None; }
        let mut sign: i128 = 1;
        if s[i] == b'-' { sign = -1; i += 1; }
        else if s[i] == b'+' { i += 1; }
        if i >= s.len() || !s[i].is_ascii_digit() { return None; }
        let mut v: i128 = 0;
        while i < s.len() && s[i].is_ascii_digit() {
            v = v.saturating_mul(10).saturating_add((s[i] - b'0') as i128);
            i += 1;
        }
        let v = (sign * v).clamp(i64::MIN as i128, i64::MAX as i128) as i64;
        Some((v, i))
    }

    let s = text.as_bytes();
    let mut out: Vec<u8> = Vec::new();
    let mut i: usize = 0;
    while i < s.len() {
        while i < s.len() && matches!(s[i], b'\n' | b'\r' | b' ' | b'\t') { i += 1; }
        if i >= s.len() { break; }
        let mut vals: [i64; 28] = [0; 28];
        let mut n: usize = 0;
        while n < 28 {
            let Some((v, j)) = parse_i64_at(s, i) else { break; };
            vals[n] = v;
            n += 1;
            i = j;
            while i < s.len() && (s[i] == b' ' || s[i] == b'\t') { i += 1; }
            if i >= s.len() || s[i] == b'\n' || s[i] == b'\r' { break; }
        }
        if n != 28 {
            while i < s.len() && s[i] != b'\n' { i += 1; }
            continue;
        }
        for v in vals { out.extend_from_slice(&v.to_le_bytes()); }
    }
    out
}

/// fbdev's payload convention is **-z-forward**: the eye sits at `cam_z` and
/// looks toward decreasing z (`to_view` keeps `w = dx*sin - dz*cos = -rel.z`
/// as the depth). The graphics pipeline's vertex stage is **+z-forward**
/// (`w = rel.z`; the convention of `tests/fb_dispatch.rs` and `--fb-proof`,
/// and the one baked into the byte-pinned SPIR-V in `src/fb_spv/`).
///
/// This adapter therefore reflects the whole scene through the origin in the
/// xz plane — camera x/z and every record's x/z, plus the camera shift — which
/// is an exact isometry: depth stays monotone in distance, the same surfaces
/// stay in front, and the rendered image is the point reflection (both axes
/// mirrored) of the CPU frame. `readback_bgrx` un-mirrors it, so a caller gets
/// the CPU-oriented, top-down frame and a byte comparison against fbdev is
/// meaningful.
///
/// Doing it here rather than in the shader is deliberate: the SPIR-V is
/// precompiled and content-pinned (`src/fb_spv/manifest.json`) and this box has
/// no SPIR-V compiler, so a source-only shader edit would make the GLSL
/// disagree with the bytes that actually execute.
#[allow(dead_code)]
fn reflect_scene(records: &mut [f32], cam_x: &mut f32, cam_z: &mut f32, shift: &mut f32) {
    *cam_x = -*cam_x;
    *cam_z = -*cam_z;
    *shift = -*shift;
    for rec in records.chunks_exact_mut(12) {
        rec[0] = -rec[0]; // x
        rec[2] = -rec[2]; // z
        // THE CUBE TURNS WITH THE CAMERA. Negating the camera and the
        // centre is a 180-degree turn about y; a cube whose own extents
        // stay positive does not turn with them, so the reflected eye sees
        // the face that was pointing AWAY (measured on the game's own first
        // frame: the near face read shade 800 where fbdev's rasterizer --
        // and the game's bash renderer -- draw 600). Rotating sx/sz with
        // the rest of the scene puts the same face, and the same shade,
        // back in front. y stays positive: the turn is about y, so a y flip
        // here would move the top face's shade onto the bottom.
        rec[3] = -rec[3]; // sx
        rec[5] = -rec[5]; // sz
    }
}

/// fbdev.c's FACE CULL, reproduced: a record whose interior contains the eye
/// draws nothing at all.
///
/// `fbdev.c` culls per face against the world eye (`FACE_N`: a face is drawn
/// only when the eye is on its outward side, which is exact for a convex,
/// closed cube). When the eye is INSIDE the cube every face is back-facing,
/// so the CPU draws nothing — correctly, since a solid cube's interior is not
/// visible from within it.
///
/// The device used to draw those faces anyway and let the depth buffer resolve
/// them, which is the same picture EVERYWHERE EXCEPT THIS ONE CASE: a face
/// that wraps the eye survives the near clip as a sliver at w == near, whose
/// projection covers the whole viewport at depth 0 — NEARER than every slab —
/// so it painted its flat shade over the entire frame. That was the occasional
/// "flat single-shade" frame the parity gate refused at 893320 px structural,
/// 0 tint. MIMEcroft's demo walks the player through the EXIT block (a white
/// cube, side shade 600 = 153, exactly the flat colour measured) and for the
/// frame or two the eye spends inside it the device showed nothing but 153
/// while the CPU showed the corridor.
///
/// Reproduced exactly from the dumped payload (/tmp/zz2-payload.txt) at any
/// camera with the eye inside that cube: 96.99% structural, 74490 px at
/// 320x240 and 893320 at 720p. Rasterizer culling is NOT the way to express
/// this here — the pinned cube index list does not wind all twelve triangles
/// consistently, so a winding test removes visible faces (measured: the
/// known-good payload went 0 -> 40/46% structural and a single cube from
/// byte-identical to 49% with CULL_BACK and CULL_FRONT) — so the rule is
/// applied to the record list instead, which is exact for a convex cube and
/// identical to what fbdev.c does per face.
#[allow(dead_code)]
fn drop_eye_inside(records: &mut Vec<f32>, ex: f64, ey: f64, ez: f64) -> usize {
    let before = records.len() / 12;
    let mut i = 0usize;
    while i * 12 < records.len() {
        let o = i * 12;
        let (cx, cy, cz) = (records[o] as f64, records[o + 1] as f64, records[o + 2] as f64);
        // extents are MILLI in this buffer (world units * 1000), so half an
        // extent is /2000 — the same conversion fbdev.c does at the payload
        // boundary.
        let hx = records[o + 3] as f64 / 2000.0;
        let hy = records[o + 4] as f64 / 2000.0;
        let hz = records[o + 5] as f64 / 2000.0;
        if hx > 0.0
            && hy > 0.0
            && hz > 0.0
            && (ex - cx).abs() < hx
            && (ey - cy).abs() < hy
            && (ez - cz).abs() < hz
        {
            records.drain(o..o + 12);
        } else {
            i += 1;
        }
    }
    before - records.len() / 12
}


/// Reproduce fbdev.c `draw_cube`'s per-face BACK-FACE CULL + thin-box
/// bottom skip on the GPU path. The CPU culls a NON-WIDE face when all
/// three vertices face away (`FACE_N`, `N·P >= 0` for every vertex; a
/// face is kept if ANY vertex has `N·P < 0`) and skips the bottom face
/// of a thin box (`!wide && sy < 100` milli). Wide boxes (floor/ceiling
/// slabs) are never culled: their visible face is whichever paints last
/// with depth-writes off, recorded in pi in CUBE_I order.
/// Without this the GPU drew all 12 triangles of every record
/// (CULL_NONE) and the culled rear faces (e.g. floor tile side/underside
/// faces) showed through wherever the CPU had cut them away — the
/// ~5,323 px ceiling/wall region and wrong floor texels at the corners.
/// Result is packed into the record pad word (index 11): sentinel
/// 4096 + bitmask of KEPT triangles (bit i = triangle i kept, CUBE_I order).
/// 0 pad (tests that
/// never set it) keeps every face, preserving prior behaviour.
#[allow(dead_code)]
fn apply_face_cull_mask(records: &mut [f32], cam_x: f64, cam_y: f64, cam_z: f64, cos_yaw: f64, sin_yaw: f64) {
    use crate::fb_program_gen::{CUBE_I, CUBE_P, FACE_N, FB_PROG_THIN_Y};
    let wide_x = crate::devices::fb_wide_x_milli().unwrap_or(1100) as f64;
    for i in 0..records.len() / 12 {
        let o = i * 12;
        let (ox, oy, oz) = (records[o] as f64, records[o + 1] as f64, records[o + 2] as f64);
        let (sx, sy, sz) = (records[o + 3] as f64, records[o + 4] as f64, records[o + 5] as f64);
        let wide = sx > wide_x;
        let thin = !wide && sy < FB_PROG_THIN_Y as f64;
        let mut mask: i32 = 4096;
        // Per-TRIANGLE test, exactly as draw_cube: it runs inside the
        // per-triangle (sorted) loop, `if (!front && !wide_box) continue;`
        for fi in 0..12usize {
            let face = fi / 2;
            if thin && face == 1 { continue; }
            let mut kept = wide;
            if !wide {
                let n = FACE_N[face];
                let nvx = n[0] * cos_yaw + n[2] * sin_yaw;
                let nvz = -n[0] * sin_yaw + n[2] * cos_yaw;
                for k in 0..3 {
                    let vi = CUBE_I[fi * 3 + k];
                    let fx = CUBE_P[vi * 3] * sx / 1000000.0 + ox - cam_x;
                    let fy = CUBE_P[vi * 3 + 1] * sy / 1000000.0 + oy - (cam_y + 0.5);
                    let fz = CUBE_P[vi * 3 + 2] * sz / 1000000.0 + oz - cam_z;
                    let dx = fx * cos_yaw + fz * sin_yaw;
                    let dz = -fx * sin_yaw + fz * cos_yaw;
                    if nvx * dx + n[1] * fy + nvz * dz < 0.0 { kept = true; }
                }
            }
            if kept { mask |= 1 << fi; }
        }
        records[o + 11] = mask as f32;
    }
}

/// Draw parsed `fb_blocks` payload. Returns 0 on success (GPU frame ready for
/// readback into the host buffer), nonzero on any error/capability/refusal —
/// caller MUST fall back to CPU for correctness (never guess). Camera/flags are
/// the host's current state (from `fb_set_camera`/`fb_frag_flags` globals).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_draw_blocks_text(
    handle: *mut c_void,
    payload: *const c_char,
    cam_x: f32, cam_y: f32, cam_z: f32, cos_yaw: f32, sin_yaw: f32, shift: f32,
    view_w: f32, view_h: f32, flags: u32,
) -> c_int {
    if handle.is_null() {
        set_err("draw_blocks: null handle");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let mut records = parse_blocks_payload(payload)?;
        if records.is_empty() {
            // Empty payload is valid (nothing drawn); clear-equivalent not
            // implied here — host decides. Refuse to guess scene state.
            return Err("blocks: empty payload (refused)".to_string());
        }
        // JS oracle has no face cull and no eye-inside drop: every face
        // of every record is emitted and clip-space clipping decides.
        // (The fbdev.c cull emulation that used to run here dropped the
        // camera-cell grass side face at rows 644-653; the CPU device
        // has its cull disabled for the same reason.)
        apply_texused_mask(&mut records, &st.texused);
        if records.is_empty() {
            return Err("blocks: empty payload (refused)".to_string());
        }
        // Tris route: build_tris_from_blocks clips in clip space
        // (f64) exactly like the JS oracle's hardware clip, then the
        // tris fragment stage writes the screen-linear z_ndc as
        // gl_FragDepth with LEQUAL. This is the proven path that
        // matches the oracle (see RasterRunner::draw_blocks).
        let push = mk_push(cam_x, cam_y, cam_z, cos_yaw, sin_yaw, shift, view_w, view_h, flags);
        st.runner.draw_blocks(
            fb_spv::BLOCKS_VERT,
            fb_spv::BLOCKS_FRAG,
            &records,
            &push,
            st.atlas_view,
        )
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            let st = &mut *(handle as *mut GpuState);
            state_err(st, e.clone());
            set_err(e);
            -1
        }
        Err(_) => {
            set_err("draw_blocks panicked");
            -1
        }
    }
}

/// Wait for the pending frame's fence without reading pixels back. Used by
/// the zero-copy present path, where the frame was rendered into the mapped
/// host-visible surface and only completion needs to be awaited.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_end_frame_wait(handle: *mut c_void) -> c_int {
    if handle.is_null() { set_err("end_frame_wait: null"); return -1; }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        st.runner.end_frame_wait()
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(&e); -1 }
        Err(_) => { set_err("end_frame_wait panicked"); -1 }
    }
}

/// Open a batched frame: every later `draw_*` call on this handle RECORDS
/// into one command buffer instead of submitting. `bash_o4_fb_gpu_end_frame_bgrx`
/// closes it with exactly one submit, one fence wait and one readback.
/// Returns 0 on success, nonzero on refusal (caller keeps the per-draw path).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_begin_frame(handle: *mut c_void) -> c_int {
    if handle.is_null() {
        set_err("begin_frame: null handle");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        st.runner.begin_frame()
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(e); -1 }
        Err(_) => { set_err("begin_frame panicked"); -1 }
    }
}

/// Close the batched frame and write the frame's pixels into `out` as BGRX
/// (the same un-mirroring `bash_o4_fb_gpu_readback_bgrx` does). One submit,
/// one fence wait, one readback — the batching contract. Nonzero on refusal;
/// the caller must keep the CPU frame.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_end_frame_bgrx(
    handle: *mut c_void, out: *mut u8, out_len: usize,
) -> c_int {
    if handle.is_null() || out.is_null() {
        set_err("end_frame: null");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let need = (st.width as usize) * (st.height as usize) * 4;
        if out_len < need {
            return Err(format!("end_frame: out_len {out_len} < {need}"));
        }
        let (w, h) = (st.width as usize, st.height as usize);
        let dst = std::slice::from_raw_parts_mut(out, need);
        st.runner.end_frame_bgrx(dst)?;
        let _ = (w, h);
        Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(e); -1 }
        Err(_) => { set_err("end_frame panicked"); -1 }
    }
}

/// Submit the open batched frame without waiting for the GPU fence. The
/// caller must later call `bash_o4_fb_gpu_end_frame_collect_bgrx` before
/// reading pixels or starting a new frame. Returns 0 on success.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_end_frame_submit(handle: *mut c_void) -> c_int {
    if handle.is_null() {
        set_err("end_frame_submit: null handle");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        st.runner.end_frame_submit_only()
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(e); -1 }
        Err(_) => { set_err("end_frame_submit panicked"); -1 }
    }
}

/// Wait for a previously submitted frame and write BGRX pixels into `out`.
/// Returns 0 on success.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_end_frame_collect_bgrx(
    handle: *mut c_void, out: *mut u8, out_len: usize,
) -> c_int {
    if handle.is_null() || out.is_null() {
        set_err("end_frame_collect: null");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let need = (st.width as usize) * (st.height as usize) * 4;
        if out_len < need {
            return Err(format!("end_frame_collect: out_len {out_len} < {need}"));
        }
        let dst = std::slice::from_raw_parts_mut(out, need);
        st.runner.end_frame_collect_bgrx(dst)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(e); -1 }
        Err(_) => { set_err("end_frame_collect panicked"); -1 }
    }
}

/// Abandon the batched frame (a pass refused mid-frame). Nothing is
/// submitted; the caller replays the frame on the CPU.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_cancel_frame(handle: *mut c_void) -> c_int {
    if handle.is_null() {
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| {
        let st = &mut *(handle as *mut GpuState);
        st.runner.cancel_frame();
    }));
    if res.is_err() { set_err("cancel_frame panicked"); return -1; }
    0
}

/// Batching evidence: ops recorded in the last frame, submissions and
/// readbacks performed. Returns 0 on success.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_frame_stats(
    handle: *mut c_void, ops: *mut u32, submits: *mut u64, readbacks: *mut u64,
) -> c_int {
    if handle.is_null() {
        return -1;
    }
    let st = &mut *(handle as *mut GpuState);
    if !ops.is_null() { *ops = st.runner.frame_op_count(); }
    if !submits.is_null() { *submits = st.runner.frame_submits; }
    if !readbacks.is_null() { *readbacks = st.runner.frame_readbacks; }
    0
}

/// Read back the current color image into `out` as **BGRX** bytes (B,G,R,255
/// per pixel, row-major, top-down), length must be >= w*h*4. Returns 0 on
/// success, nonzero on error (caller must CPU-fallback / not use output).
///
/// Both axes are mirrored here: the scene arrived through `reflect_scene`'s
/// point reflection and the vertex stage writes up-positive y into Vulkan's
/// down-positive NDC, so the target is the 180°-rotated image. Undoing exactly
/// that rotation is what makes the output comparable to fbdev's surface, pixel
/// for pixel (no sampling, no interpolation — an index permutation).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_readback_bgrx(
    handle: *mut c_void, out: *mut u8, out_len: usize,
) -> c_int {
    if handle.is_null() || out.is_null() {
        set_err("readback: null");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let need = (st.width as usize) * (st.height as usize) * 4;
        if out_len < need {
            return Err(format!("readback: out_len {out_len} < {need}"));
        }
        // Keep the cached readback staging buffer alive for the blocking tris
        // path so the next readback reuses it instead of paying a full transient
        // round trip every frame (the tris path never opens a batched frame, so
        // frame_stage would otherwise stay None).
        let rgba = st.runner.readback()?;
        if st.runner.last_frame_raw_final() {
            let w = st.width as usize;
            let h = st.height as usize;
            let dst = std::slice::from_raw_parts_mut(out, w * h * 4);
            crate::fb_draw::RasterRunner::raw_to_bgrx(&rgba, dst, w, h);
        } else {
            write_bgrx(&rgba, out, st.width as usize, st.height as usize);
        }
        Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            let st = &mut *(handle as *mut GpuState);
            state_err(st, e.clone());
            set_err(e);
            -1
        }
        Err(_) => {
            set_err("readback panicked");
            -1
        }
    }
}

/// Persistent host-visible staging surface (BGRX, final fb0 orientation) for
/// a zero-copy framebuffer alias. Returns 0 on success and fills `out`, `w`,
/// `h`; -1 if the host cannot expose one (e.g. RGBA attachment mode).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_staging_surface(
    handle: *mut c_void, out: *mut *mut c_void, w: *mut c_int, h: *mut c_int,
) -> c_int {
    if handle.is_null() || out.is_null() {
        set_err("staging_surface: null");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        if std::env::var("SH2_FB_GPU_BGRX").map(|v| v == "0").unwrap_or(false) {
            return Err("staging_surface: RGBA mode has no direct BGRX surface".to_string());
        }
        let st = &mut *(handle as *mut GpuState);
        let (p, sw, sh) = st.runner.staging_surface()?;
        *out = p as *mut c_void;
        if !w.is_null() { *w = sw as c_int; }
        if !h.is_null() { *h = sh as c_int; }
        Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(e); -1 }
        Err(_) => { set_err("staging_surface panicked"); -1 }
    }
}

/// Render a screen-aligned quad through a **generated** stage pair whose
/// SPIR-V the compiler embedded in the calling C. The pair is compiled at
/// build time from the lift's bound shaders (never hand-written here), so
/// this entry point only supplies the vertex stream and push constants the
/// bridge contract defines. Returns 0 on a real dispatch, -1 otherwise.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_draw_stages_spv(
    handle: *mut c_void,
    vspv: *const u8,
    vlen: usize,
    fspv: *const u8,
    flen: usize,
) -> c_int {
    if handle.is_null() || vspv.is_null() || fspv.is_null() || vlen < 4 || flen < 4 {
        set_err("draw_stages: null/empty stage SPIR-V");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let v = std::slice::from_raw_parts(vspv, vlen);
        let f = std::slice::from_raw_parts(fspv, flen);
        // One screen-aligned quad, aPosition/aShade/aUv (8 f32 per
        // vertex), built from the constants `stage_ref` derives the CPU
        // reference from — one source for both halves of the comparison.
        let mut verts: Vec<f32> = Vec::with_capacity(48);
        for i in [0usize, 1, 2, 0, 2, 3] {
            let p = STAGE_QUAD_POS[i];
            let uv = STAGE_QUAD_UV[i];
            verts.extend_from_slice(&[
                p[0] as f32,
                p[1] as f32,
                0.0,
                STAGE_QUAD_SHADE as f32,
                STAGE_QUAD_SHADE as f32,
                STAGE_QUAD_SHADE as f32,
                uv[0] as f32,
                uv[1] as f32,
            ]);
        }
        let mut push = crate::fb_draw::PushConstants {
            cam0: [0.0; 4],
            cam1: [0.0; 4],
            cfg: [0; 4],
        };
        // uObjPos/uScale/uBlockColor in world units; the generated vertex
        // stage applies fbdev's milli conversion itself.
        let raw = &mut push as *mut crate::fb_draw::PushConstants as *mut f32;
        let (op, sc, bc) = (
            STAGE_QUAD_UNIFORM_OBJ_POS as f32,
            STAGE_QUAD_UNIFORM_SCALE as f32,
            STAGE_QUAD_UNIFORM_BLOCK_COLOR as f32,
        );
        for (i, w) in [op, op, op, sc, sc, sc, bc, bc, bc].iter().enumerate() {
            *raw.add(i) = *w;
        }
        // INTO the frame, not instead of it: a stage split is one more
        // draw in the frame the blocks pass already started.
        st.runner.draw_stages_over(v, f, &verts, &push, st.atlas_view)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => {
            set_err(&e);
            -1
        }
        Err(_) => {
            set_err("draw_stages panicked");
            -1
        }
    }
}

/// Upload texstore data.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_upload_texstore(
    handle: *mut c_void,
    data: *const u32,
    words: usize,
) -> c_int {
    if handle.is_null() || data.is_null() { set_err("upload_texstore: null"); return -1; }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let slice = std::slice::from_raw_parts(data, words);
        st.runner.upload_texstore(words as u32, slice)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(&e); -1 }
        Err(_) => { set_err("upload_texstore panicked"); -1 }
    }
}

/// Draw tris (blocking: draw + readback).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_draw_tris(
    handle: *mut c_void,
    payload: *const c_char,
    w: c_int, h: c_int,
    flags: c_int, vw: c_int, vh: c_int,
    crack: c_int,
    clear: u32,
    out: *mut u8,
    out_len: usize,
) -> c_int {
    if handle.is_null() || payload.is_null() || out.is_null() { set_err("draw_tris: null"); return -1; }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let cstr = std::ffi::CStr::from_ptr(payload);
        let text = cstr.to_str().map_err(|e| format!("draw_tris: {}", e))?;
        let bytes = parse_tris_payload(text);
        st.runner.begin_frame()?;
        st.runner.draw_tris_pass(&bytes, w as u32, h as u32, flags as u32, vw as u32, vh as u32, crack, clear != 0, fb_spv::TRIS_VERT, fb_spv::TRIS_FRAG, st.atlas_view as _)?;
        // readback
        let dst = std::slice::from_raw_parts_mut(out, out_len);
        st.runner.end_frame_bgrx(dst)?;
Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(&e); -1 }
        Err(_) => { set_err("draw_tris panicked"); -1 }
    }
}

/// Draw the 2D overlay records into the OPEN GPU frame (no readback):
/// `records` is `n` OvRecs of OV_REC_WORDS f32 each. The overlay vertex
/// stage places the quads/triangles in viewport `view_w`x`view_h`, and the
/// fragment stage samples the atlas for image records.
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_draw_overlay(
    handle: *mut c_void,
    records: *const f32,
    n_records: u32,
    view_w: f32,
    view_h: f32,
) -> c_int {
    if handle.is_null() || records.is_null() || n_records == 0 {
        set_err("draw_overlay: null/empty");
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        if !st.runner.frame_is_open() {
            return Err("draw_overlay: no open GPU frame".to_string());
        }
        if st.atlas_view == 0 {
            return Err("draw_overlay: no atlas uploaded".to_string());
        }
        let words = (n_records as usize)
            .checked_mul(crate::fb_draw::OV_REC_WORDS)
            .ok_or("draw_overlay: record count overflow")?;
        let recs = std::slice::from_raw_parts(records, words);
        if st.runner.hud_direct_enabled() {
            // The runtime's GPU-HUD recorder submits the frame's complete
            // record list (static under dynamic, erase markers included) at
            // frame close; rasterize it straight into the world colour image
            // — no HUD layer, no full-screen composite, no extra pass.
            st.runner.draw_hud_direct(
                fb_spv::OVERLAY_VERT,
                fb_spv::OVERLAY_FRAG,
                recs,
                view_w as u32,
                view_h as u32,
                st.atlas_view as _,
            )?;
            return Ok(());
        }
        st.runner.draw_hud_overlay(
            fb_spv::OVERLAY_VERT,
            fb_spv::OVERLAY_FRAG,
            recs,
            view_w as u32,
            view_h as u32,
            st.atlas_view as _,
        )?;
        st.runner.composite_hud(fb_spv::COMPOSITE_VERT, fb_spv::COMPOSITE_FRAG)
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(&e); -1 }
        Err(_) => { set_err("draw_overlay panicked"); -1 }
    }
}

/// Draw tris (async submit, no readback).
#[no_mangle]
pub unsafe extern "C" fn bash_o4_fb_gpu_draw_tris_submit(
    handle: *mut c_void,
    payload: *const c_char,
    w: c_int, h: c_int,
    flags: c_int, vw: c_int, vh: c_int,
    crack: c_int,
    clear: u32,
) -> c_int {
    if handle.is_null() || payload.is_null() { set_err("draw_tris_submit: null"); return -1; }
    let res = catch_unwind(AssertUnwindSafe(|| -> Result<(), String> {
        let st = &mut *(handle as *mut GpuState);
        let cstr = std::ffi::CStr::from_ptr(payload);
        let text = cstr.to_str().map_err(|e| format!("draw_tris_submit: {}", e))?;
        let bytes = parse_tris_payload(text);
        st.runner.begin_frame()?;
        st.runner.draw_tris_pass(&bytes, w as u32, h as u32, flags as u32, vw as u32, vh as u32, crack, clear != 0, fb_spv::TRIS_VERT, fb_spv::TRIS_FRAG, st.atlas_view as _)?;
        st.runner.end_frame_submit_only()?;
        Ok(())
    }));
    match res {
        Ok(Ok(())) => 0,
        Ok(Err(e)) => { set_err(&e); -1 }
        Err(_) => { set_err("draw_tris_submit panicked"); -1 }
    }
}

#[cfg(test)]
mod parse_tris_payload_tests {
    use super::*;
    fn rec(vals: &[i64]) -> Vec<u8> {
        let mut b = Vec::new();
        for v in vals { b.extend_from_slice(&v.to_le_bytes()); }
        b
    }
    #[test]
    fn well_formed_one_per_line() {
        let line = (0..28).map(|i| i.to_string()).collect::<Vec<_>>().join(" ");
        let vals: Vec<i64> = (0..28).collect();
        assert_eq!(parse_tris_payload(&format!("{line}\n")), rec(&vals));
    }
    #[test]
    fn two_records_on_one_line_match_c() {
        // tris_fill does not consume the rest of the line after 28 fields,
        // so a second record may follow on the same line.
        let a: Vec<String> = (0..28).map(|i| i.to_string()).collect();
        let b: Vec<String> = (28..56).map(|i| i.to_string()).collect();
        let text = format!("{} {}\n", a.join(" "), b.join(" "));
        let vals: Vec<i64> = (0..56).collect();
        assert_eq!(parse_tris_payload(&text), rec(&vals));
    }
    #[test]
    fn junk_suffix_keeps_number_like_strtoll() {
        let mut parts: Vec<String> = (0..28).map(|i| i.to_string()).collect();
        parts[0] = "0x".to_string();
        let text = parts.join(" ") + "\n";
        let mut vals: Vec<i64> = (0..28).collect();
        vals[0] = 0;
        // strtoll("0x") reads 0, then stops the field; next field sees junk 'x'
        // so the record has <28 fields and is skipped. The stream then
        // resumes at the next line. With only one line, output is empty.
        assert_eq!(parse_tris_payload(&text), Vec::<u8>::new());
        let _ = vals;
    }
    #[test]
    fn junk_suffixed_number_then_valid_fields() {
        // "12abc 13 ..." : strtoll reads 12, then 'abc' blocks the next field,
        // so this record is short and skipped to end of line.
        let mut parts: Vec<String> = (0..28).map(|i| i.to_string()).collect();
        parts[0] = "12abc".to_string();
        let text = parts.join(" ") + "\n";
        assert_eq!(parse_tris_payload(&text), Vec::<u8>::new());
        // A clean record on the next line still parses.
        let good: Vec<String> = (0..28).map(|i| i.to_string()).collect();
        let text2 = format!("12abc 13\n{}\n", good.join(" "));
        let vals: Vec<i64> = (0..28).collect();
        assert_eq!(parse_tris_payload(&text2), rec(&vals));
    }
    #[test]
    fn overflow_clamps_like_strtoll() {
        let mut parts: Vec<String> = (0..28).map(|_| "99999999999999999999".to_string()).collect();
        let text = parts.join(" ") + "\n";
        let mut vals: Vec<i64> = vec![i64::MAX; 28];
        let got = parse_tris_payload(&text);
        assert_eq!(got, rec(&vals));
        parts[0] = "-99999999999999999999".to_string();
        parts[1..].iter_mut().for_each(|p| *p = "0".to_string());
        let text2 = parts.join(" ") + "\n";
        vals[0] = i64::MIN;
        for i in 1..28 { vals[i] = 0; }
        assert_eq!(parse_tris_payload(&text2), rec(&vals));
    }
    #[test]
    fn short_line_skipped_and_next_line_ok() {
        let good: Vec<String> = (0..28).map(|i| i.to_string()).collect();
        let text = format!("1 2 3\n{}  \n", good.join(" "));
        let vals: Vec<i64> = (0..28).collect();
        assert_eq!(parse_tris_payload(&text), rec(&vals));
    }
    #[test]
    fn empty_and_no_valid_records_give_empty() {
        assert_eq!(parse_tris_payload(""), Vec::<u8>::new());
        assert_eq!(parse_tris_payload("  \n\t\n"), Vec::<u8>::new());
        assert_eq!(parse_tris_payload("hello\n"), Vec::<u8>::new());
    }
}
