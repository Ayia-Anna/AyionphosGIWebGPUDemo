# AyionphosGI WebGPU Showcase

A Godot WebGPU demo for comparing AyionphosGI and rendering settings. The HUD controls GI, TAA, glow, 3D render scale, and directional sunlight intensity. Use the same camera view and wait for rendering to stabilize when comparing settings.

The project requires the custom Godot build containing AyionphosGI and the WebGPU renderer. The Web export preset's custom template path is specific to the original development machine and should be changed for other installations. The `docs` directory contains a Web export for GitHub Pages.

## Debug profiling

The separate `/debug/gi-on/` and `/debug/gi-off/` exports use a debug WebGPU template. Add `?profile=1` to enable GPU profile output in the browser developer console; omit it for ordinary debug runs. The instrumented Godot engine adds TAA and AyionphosGI stage markers and reports a smoothed submit-to-completion latency. This latency includes queued work and browser callback scheduling. Profiling splits compute lists and adds GPU timestamp passes, so compare against an unprofiled run and do not treat the stage intervals as pure shader time. The release export is not instrumented.

Add `?stats=1` to the debug URL to sample diffuse and glossy ray counts asynchronously every 31 frames. Counts are diagnostic and should be collected separately from timing; the default debug URL and release export leave them disabled. See the engine's `platform/web/WEBGPU_PROFILING.zh-CN.md` for field definitions and limitations.
