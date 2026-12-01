# Local AI in Easy

Easy can use a model server running on the same device. Start the server yourself and choose **Local** in **Settings → AI assistance**. Easy keeps offline capture and manual planning available when the endpoint is unavailable.

## Start a Linux CPU runtime

Download the Linux build of llama.cpp and a trusted instruct GGUF file. Keep both outside the Easy repository. The command below was checked with llama.cpp b12657 and Qwen2.5-1.5B-Instruct Q4_K_M. The downloads and checksums are in the benchmark instructions. [Pinned runtime and model](local-inference-benchmark.md#reproduce)

Set the paths to your extracted executable and downloaded model. Leave the server running in this terminal while using it in Easy.

```sh
easy_llama_server=/absolute/path/to/llama-server
easy_local_model=/absolute/path/to/qwen2.5-1.5b-instruct-q4_k_m.gguf
easy_local_port=11434

"$easy_llama_server" --model "$easy_local_model" \
  --host 127.0.0.1 --port "$easy_local_port" --alias easy-local \
  --ctx-size 4096 --parallel 1 --threads 2 --threads-batch 2 \
  --gpu-layers 0 --poll 0 --reasoning off --no-warmup --offline \
  --no-ui --no-slots --cors-origins "http://127.0.0.1:$easy_local_port" \
  --no-cors-credentials
```

From a second terminal, check that the service is ready and advertises `easy-local`.

```sh
curl --noproxy '*' -fsS http://127.0.0.1:11434/health
curl --noproxy '*' -fsS http://127.0.0.1:11434/v1/models
```

Use these settings in Easy. If you chose a different unused port, enter it in **Base URL** and both checks above.

| Setting | Value |
| --- | --- |
| Route | **Local** |
| Base URL | `http://127.0.0.1:11434/v1` |
| Model | `easy-local` |
| Request limits → Maximum input tokens | `3072` |
| Request limits → Maximum output tokens | `256` |

The **Local** route accepts literal `127.0.0.1` and `[::1]` HTTP addresses. Easy adds `/chat/completions` to the base URL and sends no API credential. After entering the base URL, use **Check connection** to read the runtime's advertised IDs. This sends a single `GET /models` to the configured loopback base. Choose a listed model or enter its ID yourself, then select **Save settings**.

In capture review, enter a short synthetic item and choose **Review with AI**. **Confirm local requests** shows the fields being sent before dispatch. **Include optional context** separately allows fields such as custom category labels and eligible timing history.

**Structured replies** requests JSON Schema for capture, duration estimates and subtasks from compatible local servers such as the pinned llama.cpp build. It is off by default. The schema narrows replies to the offered fields. Review the result and confirm each suggested change. Turn the option off if your server rejects the format.

Local requests use the model server's memory and CPU. **Suggest durations** enables estimate review. **Use spare capacity** opts into preparing estimates while the workspace is open and idle. **Group estimates while active** spaces local attempts at least 20 minutes apart, up to six a day. Easy cancels active local inference when the app backgrounds. An automatic duration estimate can retry once after a transient connection failure or an HTTP 503 response. The delay is at least 30 minutes, and the retry uses the usual foreground cadence and daily limit. Stop the separate server with `Ctrl+C` to reclaim its memory.

Local duration requests ask for a single estimate by default. Enable **Suggest duration ranges** in **AI assistance** for a compatible Local model. Editing the Local model or endpoint turns this option off until you choose it again. Easy uses the range prompt when the configured request limits allow it. The existing **Include optional context** setting controls whether requests share timing evidence. The Qwen3-4B CPU test returned 10 validated ranges in 12 cases. The two tested smaller checkpoints returned zero validated ranges. [Paired tests](local-inference-benchmark.md#optional-planning-ranges)

**Use estimate** saves the reviewed point value. **Timing history** can offer a median from recent comparable completed work and shows the observed range using records on the device.

On the paid API route, explicit duration requests can ask for a planning range. Adaptive automatic estimates ask for a range when the accrued allowance can support at least three full requests a day. With less headroom, Easy requests a point estimate with a lower token ceiling and reserves less. Eligibility still uses the full request quotation, the accrued allowance and the monthly forecast. Easy validates any returned range and shows it alongside the point estimate.

The allowance card shows the saved GBP limit, settled charges, available funds and the forecast for the end of the current month. Held amounts reduce what is available until a request settles. Fixed-price recordings count at their configured ceiling. The card also shows the current automatic estimate pace and flags provider-reported usage above a reservation. Tasks, photos and recordings draw from the same allowance.

The supplied Qwen checkpoint accepts text. Meal photo suggestions require a separate compatible vision model. The capture validator can discard model replies that omit evidence or use an unsupported shape. The saved capture remains available for manual review. [Capture and estimate results](local-inference-benchmark.md)

## Offline voice on desktop

Open **Settings → Voice transcription** and select the extracted `whisper-cli` executable and a Whisper GGML `.bin` model. Easy checks the paths and model header when saving and launches the executable when you choose to transcribe a recording. Keep the libraries next to the executable in the extracted runtime. Transcription puts editable text in the capture for review. [Verified runtime and model files](local-inference-benchmark.md#offline-speech-pilot)

On native desktop, a saved recording also offers **Set up local transcription** if the executable or model needs configuring. Saving the setup returns to the same recording. If a configured file moves, reopen setup from the recording to select its new location, then choose **Transcribe locally**.

On Linux, Easy caps Whisper worker threads at the process's available CPUs, up to four. [Native adapter timings](local-inference-benchmark.md#linux-transcription-adapter-and-cpu-affinity)

## Optional cloud transcription

In **AI assistance**, select **API** and configure an OpenAI-compatible HTTPS base URL, chat model, API key and GBP allowance. Enable **Cloud transcription** and enter the audio model and the highest price the provider can charge for one five-minute WAV request. The provider must accept the same API key at the base URL's `/audio/transcriptions` endpoint and return a JSON `text` field. Easy counts the full configured amount once a request leaves the device, even if no transcript arrives. Use the provider's account controls for an independent billing limit.

Record a voice note from **Capture** on desktop or **+** on mobile. Easy saves the recording first and uses the configured local transcriber when available. With cloud transcription enabled and no local transcriber configured, Easy sends the new recording to your provider. You can also choose **Transcribe with API** on a saved recording. The draft retains the audio and editable transcript while you review the suggested items. You can play the original or type a transcript yourself.

## Ask Easy

Choose **Ask Easy** in the desktop toolbar or under **+** on mobile. Chat uses your configured model and sends recent conversation turns with each request. Turn on **Include today** to share a short list of today’s open tasks and calendar events. The microphone uses your configured transcriber and puts the result in the message field for editing before you send. **Draft items** in the chat menu lets you review tasks, events, or notes from your latest message. Chat history is stored on this device.

## Browser gateway

The browser starts in **Offline** mode. For text capture, task breakdown and duration estimates, enter the base URL of an HTTPS gateway you control in **AI assistance**. Easy appends `/chat/completions`. The gateway needs a compatible chat JSON contract and should allow the app's exact origin to make `POST` requests with `Authorization` and `Content-Type` headers. Set the model name, GBP rates, and monthly limit for that gateway. Use a short-lived token your gateway issued. Keep the upstream provider's private key and authoritative billing limits on your gateway.

Easy keeps the token in memory for the current tab and discards it when the tab reloads, the gateway changes or you switch to Offline. The gateway settings and GBP ledger persist in the browser on that origin. Browser requests omit cookies and referrer, skip the browser cache, and stop at redirects. Capture and other explicit AI actions send their input to the configured gateway when selected. Easy checks the allowance before sending and shows suggestions for review before they become records. Automatic foreground estimates require separate approval and pause until the tab has a token. Use the installed app for Local models.

If the browser can open Easy's attachment storage, you can enable **Meal photo suggestions** and **Cloud transcription** for the same gateway. The configured chat model must accept image input for photo review. The audio model uses `/audio/transcriptions` and shares the session token. With meal photo suggestions enabled, choosing a meal photo saves the original as a draft and sends a bounded PNG of its first frame for suggestions. Choose and edit the foods before saving. Cloud transcription sends the selected saved WAV. The browser cancels an in-progress request when the app leaves the foreground and preserves its allowance accounting. Originals stay in browser storage. Browser image decoding depends on the browser's supported photo formats. [Chromium TLS fixture](../tool/benchmark/browser_ai_media_gateway.py)

## Suggest subtasks

Open a task and choose **Break down**. Easy can find steps described in the title and lets you add your own. With a configured Local model or HTTPS API, **Suggest with AI** sends the title and a temporary request ID. Select **Include task notes** if the saved notes should also inform the request. AI steps appear unchecked beside your draft steps. Edit and choose the ones you want, then select **Add selected** to save them under the task.

## Native lifecycle evidence

A Linux release frozen at `5883bb6` used a disposable Xfwm/X11 desktop and a synthetic HTTP responder listening on an ephemeral IPv4 loopback port. The run saved Local settings through the UI, declined one capture disclosure without sending a request, and closed an approved request's connection when the window was minimized. Restoring the window allowed a fresh reviewed category proposal. The workspace still had its original single task.

The same run opted into automatic estimates and minimized the window for 130 seconds. No automatic request began during that interval. After restoring the window, one automatic request ran once the workspace was idle. Its 35-minute result remained a proposal until it was accepted in Settings. The test observed exactly two approved capture calls and one estimate call. The requests carried no credential, and SQLite integrity checks passed after confirmation. [Native lifecycle evidence](benchmark-results/native-local-ai-lifecycle-epyc-20261124.json)

Run the fixture with Xvfb, Xfwm, xdotool, ImageMagick, Tesseract and Pillow installed. It uses a private display, profile and session bus.

```sh
dbus-run-session -- python3 tool/benchmark/native_local_ai_lifecycle.py \
  --binary "$easy_bundle/easy" --app-revision 5883bb666c7146d058f56127581efb7873e15be5 \
  --output /tmp/easy-local-ai-lifecycle.json
```

## CPU and memory observations

The controlled profiles used real CPU inference on a shared Linux VM. At a 512-token context, Qwen2.5 0.5B peaked around 602 MiB RSS on one logical CPU with a 1.5 GiB address-space limit and failed to initialize under 1 GiB. Qwen2.5 1.5B peaked around 1.74 GiB RSS in its one-CPU profile. Qwen3 4B could not map under a 2 GiB address-space ceiling. Its successful one-CPU profile peaked around 4.1 GiB. Memory grows with the runtime settings and model size. [CPU and memory profiles](local-inference-benchmark.md#measured-results)

In two six-minute desktop runs, the same Easy release navigated the same 11,721-record fixture on one logical CPU. The mixed run shared that CPU with a separate Qwen2.5 0.5B process. A navigation cycle switched and scrolled all desktop destinations before resizing. Selected-route and mobile orbit checks sampled every fifth cycle.

| One-CPU Easy run | Navigation cycles | Selected desktop routes | Mobile orbit checks | App peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Control, 363.85 s | 50 | 40/40 | 10/10 | 454 MiB |
| With model work, 365.79 s | 46 | 40/40 | 10/10 | 454 MiB |

Both runs retained the exact workspace revision and digest, passed SQLite integrity checks and had zero OOM kills. The containing 483.6-second synthetic model soak completed 66 schema-constrained requests with a 7.59-second median and 11.26-second p95. Twelve replies matched all expected fields. The model load was a separate authenticated local benchmark, and the Easy window ran its normal navigation during the overlap. [Mixed and control evidence](benchmark-results/native-local-contention-epyc-20261124.json)

The production structured capture option was exercised with Qwen2.5 1.5B on two logical CPUs during other workspace activity. The server used a 3 GiB address-space limit, a 4,096-token context and a 160-token response limit. Three of 11 eligible requests returned a valid draft within Easy's 30-second deadline. Two matched the expected metadata and eight requests timed out. The three accepted responses had a 21.76-second median. Eight offline controls made zero provider requests. [Production capture evidence](benchmark-results/provider-metadata-qwen15-production-schema-20261124.json)

The same production benchmark used Qwen2.5 0.5B on one logical CPU with a 1.5 GiB address-space limit in a later run. All 11 eligible replies met the structural check, and three matched the expected metadata. Median request time was 4.35 seconds, peak server RSS was about 651 MiB, and the cgroup recorded zero OOM kills. This run and the 1.5B run took place during different shared-host workloads. [One-CPU production evidence](benchmark-results/provider-metadata-qwen05-production-schema-20261124.json)
