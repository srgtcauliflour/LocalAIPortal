# LocalAIPortal

LocalAIPortal runs Stable Diffusion and MLX chat on iPhone. Studio opens first. Once a model is installed, generation and editing run locally. Opening Models or switching categories no longer starts a network search.

## Studio

1. In **Models → Image**, search Hugging Face and open a repository. Choose a compiled Core ML Stable Diffusion 1.x, 2.x or SDXL variant. Prefer **Built for iPhone**. Look for **Create and edit** if you want to work from an existing image. For ZIP archives the app checks after unpacking. A standalone image checkpoint such as a `.safetensors` file cannot run directly.
2. In **Studio**, describe the finished image. You can add a negative prompt or choose Ink, Painting or Cel shading. **As written** keeps your prompt unchanged. Start with Draft (10 steps), then try Balanced (20) or Detail (32) with the same seed. These buttons only change steps. Individual models may need different settings.
3. For edits, pick an image stored on the phone or tap **Edit** under a preview. Studio switches to an installed encoder-equipped model if needed. Paint and erase to select a region, or leave the mask clear for a whole-image edit. A lower change amount keeps more of the input. Imported photos are oriented and downsampled to at most 1536 pixels on the long edge. The model processes a padded frame at its native resolution, then the app removes the padding and blends at the working image size.
4. Choose one to four variations. The app renders them one at a time using consecutive seeds and a single loaded pipeline. Seeds wrap at 4294967295. Cancelling waits for the current loading operation or inference step. Completed previews remain available. Use **Show original** to compare an edit and **Use seed** to pin a variation for the next run.
5. Tap **Save** to keep a PNG in the local gallery. Tap **Save to Photos** for an external copy. Use **Edit in Studio** from the gallery to resume with that image as a new source. A saved PNG does not include the prompt, seed or editable mask.

## Privacy and storage

- The first successful result of a new batch replaces the previous previews. **Clear** removes the current prompts, source, mask and previews. Closing the app can also discard unsaved work. Existing gallery files are retained.
- Studio covers its interface while the app is inactive. This does not require authentication or prevent screenshots. New gallery files use complete file protection and saving marks the gallery directory for exclusion from future backups. Keep a separate copy of anything you need after uninstalling.
- Model searches, repository listings and downloads contact Hugging Face when requested. System Photos may fetch cloud-only originals or sync exports according to your iPhone settings. Use downloaded originals and the in-app gallery for an offline workflow. Studio does not send prompts or images to Hugging Face.
- The existing model safety preference is unchanged. The app still supports streaming MLX chat, saved conversations and chat settings. The chat and image engines take turns using memory.

## Not in this version

- **LoRA add-ons.** Core ML models are compiled ahead of time and cannot take a LoRA at run time. Use a model that already has the style merged in.
- **GGUF chat models.** Only MLX-format models load. Most popular models have an MLX conversion (search the name plus "mlx").
- **True inpainting models.** Painted-area editing runs image-to-image and then blends the result into your photo.
- **Background downloads.** Keep the app open while a model downloads; an interrupted download continues from the last finished file.

## Build and test

GitHub Actions runs **Build check** on app changes on main and feature branches. Feature builds attach an unsigned Debug IPA for 14 days. Extract the artifact ZIP, then sign the IPA before installing. The separate **Build IPA for sideloading** workflow publishes a Release IPA when manually run.

On a Mac, run `swift test --package-path Packages/StableDiffusion` for the scheduler and pixel conversions, and `bash Tests/run-studio-checks.sh` for Core Image and model selection checks. These tests use synthetic data and require no model download.

### Device checks

- Install an editing model. Enable Airplane Mode with Wi-Fi off. Generate two variations with starting seed 4294967295. Check that the second seed is 0. Pin a seed and render again.
- Edit a local portrait at four steps and 10% change. Check that the entire frame remains visible. Paint a wide stroke and a fine one, erase part, undo, redo, close the editor and reopen it. Compare the result against the original outside the mask.
- Cancel a batch after the first preview. Save one result, clear the session and relaunch. Only the saved result should appear in the gallery. Confirm the app switcher hides Studio, the gallery and the mask editor.
- During rendering, verify that chat generation, unloading and model deletion are unavailable. Check that they resume when the render stops.

### Optional TestFlight workflow

The separate TestFlight workflow lives in `srgtcauliflour/ImJustHereForGithubActions`, because that is where the Apple API key secrets (`APPLE_KEY_ID`, `APPLE_ISSUER_ID`, `APPLE_API_PRIVATE_KEY`) are stored, and GitHub does not share secrets between repositories.

1. In that repository open **Actions** → **LocalAIPortal TestFlight** → **Run workflow**. The bundle ID defaults to `com.srgtcauliflour.localaiportal`.
2. The first run registers the bundle ID with Apple and then stops, asking for an app record. Create it at appstoreconnect.apple.com → **Apps** → **+** → **New App**: platform iOS, any free name, that bundle ID, any SKU.
3. Run the workflow again. A full build takes roughly 20 to 40 minutes. If it fails, the run summary lists the compile errors and the full log is attached as `localaiportal-build-log`.
4. In App Store Connect open the app → **TestFlight** → **Internal Testing**, create a group and add yourself. Install Apple's **TestFlight** app on the iPhone; the build appears a few minutes after the workflow finishes.

Each run signs with a certificate created for that run and revoked when it ends, so no signing material is stored in either repository. The API key needs the Admin or App Manager role for this. If the account already holds the maximum number of distribution certificates, revoke an unused one first.

TestFlight builds stop working after 90 days. Run the workflow again to get a fresh one.

## Using it

1. **Models** tab → pick **Chat** or **Image** → search → open a result → **Download**.
2. For images choose a version marked **Built for iPhone** (split-einsum). The first load of an image model takes a few minutes while iOS prepares it.
3. For chat, 4-bit models up to about 8B parameters suit a 12 GB iPhone. Larger ones may be closed by iOS.
4. Starting a render or a chat reply unloads the other model if necessary.

Some models on Hugging Face ask you to accept terms first. Accept them on the website, create a read token there, and paste it into **Settings**.

## How it is put together

- `App/` – SwiftUI source.
- `Packages/StableDiffusion/` – Apple's `ml-stable-diffusion` Swift library (MIT-style licence, see `LICENSE.md` there) with the Stable Diffusion 3 files removed.
- `project.yml` – XcodeGen project definition; the Xcode project is generated during the build.
- `fastlane/Fastfile` – signing, build and upload, run by the workflow in the Actions repository.

Chat uses [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) with the tokenizer from [swift-transformers](https://github.com/huggingface/swift-transformers).
