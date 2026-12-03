# Brief: brand

Make the app icon, the Top Shelf images and the launch screen. SPEC 7.

## You own
- `BiliTV/BiliTV/Resources/Assets.xcassets/` (the icon stacks, Top Shelf images, launch assets)
- `scripts/brand/` (the script that draws every image, so the artwork can be regenerated and tuned)

## What to build
- An original mark. Do not use Bilibili's logo, wordmark or mascot, and do not imitate them.
- The concept in SPEC 7: a deep gradient ground from near-black blue into magenta; a middle layer
  with one translucent screen shape; a white play triangle in front with three round-ended lines of
  different lengths trailing to its right, standing for danmaku. Refine it until it reads at the
  size of a Home Screen icon seen from three metres: one idea, few shapes, strong silhouette.
- Three layers (back, middle, front) for the tvOS icon at 400x240 and 800x480, and for the App
  Store icon at 1280x768. Foreground shapes have crisp edges and stay inside the safe zone so the
  parallax crop never cuts them; the back layer is full-bleed and opaque.
- Top Shelf images at 1920x720 and 2320x720 with their 2x versions: the mark and the name on the
  same ground, composed for the wide format.
- Launch screen assets that match (the current launch colour and logo are placeholders).
- Draw everything from code (a Swift script with CoreGraphics, or another tool already on this
  machine; no new dependencies and no downloaded artwork or fonts). Keep each file small: the
  repository rejects files over 5 MB.

## Verification
- Render a flat composite of the three layers and look at it at full size and scaled down to
  200 pixels wide. Check the layers separately for edge quality and for content near the borders.
- Build the app with `scripts/sim-build.sh` to prove the asset catalogue compiles, install it in
  the simulator, and take a screenshot of the Home Screen showing the icon.
- List the image paths and the screenshots in your report.
