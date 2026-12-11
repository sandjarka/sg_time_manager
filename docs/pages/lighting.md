# 3D lighting and preview

## Set up the scene

Add a `DayNightCycle` and assign the sun, moon, `WorldEnvironment` and any daytime lights in the Inspector. The cycle controls sun and moon direction and energy, ambient light, and fog enabled in the authored Environment. It updates every 0.1 real seconds by default and responds immediately to explicit time changes.

- **NightSky** adds procedural stars. Give a large `SphereMesh` a `ShaderMaterial` using `night_sky.gdshader` in `MeshInstance3D.material_override`. Place the camera inside the sphere and disable shadow casting on the mesh. Assign the mesh to **Target** and bind **Cycle**. Stars are fully visible at solar elevation −18° and fade out by −5°.
- **ToonSky** blends night, dusk and day using solar elevation. In the Environment, set **Background → Mode** to **Sky**, create a `Sky` resource and assign a `ShaderMaterial` using `toon_sky.gdshader` to **Sky Material**. Assign the same `WorldEnvironment` to `ToonSky` and `DayNightCycle`, and bind **Cycle**. To blend stars into this sky, assign **Toon Sky** on `NightSky` in place of its mesh target.
- **StreetLamp** controls lights and optional mesh emission from solar elevation. Bind **Cycle** and one or more lights. To drive emission, assign an **Emissive Mesh** with a `StandardMaterial3D`. The default fade is at full intensity at −5° and off at +1°.

Use one controller per animated property. Components copy the resources they control. The clock, calendar and scheduler also work in 2D and headless projects.

## Tune the lighting

Use the cycle's inline settings or assign a `LightingProfile` to share sun, moon, ambient and fog settings across scenes. Curves and gradients can override individual channels. `set_lighting_profile(profile)` applies a profile at the current time. Pass `null` to return to the inline settings.

The default solar orbit rises at local 06:00 and sets at 18:00. Adjust visual sunrise, yaw and tilt for the scene. The clock's sunrise and sunset still control gameplay phases and rate. The approximate astronomical option uses latitude, longitude and the regional date for its sun calculation.

The moon has its own orbit and horizon visibility. Set its epoch to the new-moon instant. The full moon occurs half a period later. The configured moon energy is the maximum before phase and visibility are applied. Loading a saved clock time recalculates the moon and stars from the scene settings.

Use `star_density` on the stars material to tune density. Set a positive rotation period or twinkle strength to animate the stars in game time. Custom spatial materials can use `night_blend` and optionally declare `star_intensity`, `star_rotation` (radians), `star_twinkle_strength` and `star_twinkle_phase` (0 to less than 1) as float uniforms. For a custom world sky material, set `NightSky.parameter` to its float blend uniform.

Managed exposure requires `manage_exposure` on the profile, an assigned exposure camera, physical light units and Forward+ or Mobile with an active RenderingDevice. Camera and world attributes may be practical or absent. Compatibility uses scene exposure.

## Preview in the editor

Select `DayNightCycle` and enable **Preview Enabled** in the Inspector. The preview appears above the node in the **3D viewport**. Scrub **Preview Hour** to preview a time on day one. Assign **Preview Camera**, **Preview Geometry** and **Preview Lights** to frame your scene and include its objects. Add the star sphere to **Preview Geometry** if you use mesh stars. Clear **Preview Enabled** to close the panel. The preview uses temporary copies and its settings are excluded from scene storage.
