# AI Provider Compatibility Matrix

Snapshot: 2027-01-01, implementation head `d056df9273b49b59c89fc82cfe81b0e6618b7aff`. “Docs verified” means official documentation was located for the endpoint/protocol/authentication listed. It does not mean a live request was made. No provider was contacted with a real key, and no unknown key was probed.

Final source distinction: the app exposes 18 documented fixed profiles plus saved custom compatible endpoints. Model discovery is available only for profiles with an explicitly verified list route; other providers require manual model IDs. Custom REST configuration can map bounded request templates and response/model-list/capability JSON paths. The API connection test sends one minimal request only after the user taps it and selects a provider/model. Adapter coverage is mocked, not live-provider verification. PR CI run [53089464237](https://github.com/rsssss00123654-web/court-pairvi-app/actions/runs/53089464237) passed analyze, 1,199 Flutter tests and split APK builds on source SHA `d056df9` (armeabi-v7a 51.62 MB, arm64-v8a 60.26 MB, x86_64 63.59 MB).

## Verified protocol profiles

| Provider | Officially documented interface | Authentication | Model discovery | App status |
|---|---|---|---|---|
| OpenAI | Chat Completions `/v1/chat/completions`; Responses `/v1/responses` | Bearer API key | `/v1/models` | Chat profile in gateway; Responses adapter; live access untested |
| Google Gemini | `generateContent` | `x-goog-api-key` | `GET /v1beta/models` (paginated) | Filters catalog by documented generation method; live access untested |
| Anthropic | Messages `/v1/messages` | `x-api-key`, `anthropic-version` | `/v1/models` (paginated) | Gateway profile and shared consent-gated text batch; live auth untested |
| OpenRouter | OpenAI-compatible Chat and Responses | Bearer API key | `/api/v1/models/user` for API-key-accessible catalog | Gateway discovers the account-filtered catalog and maps only typed `architecture.input_modalities` values to text/vision capability tags; unknown metadata stays unknown. Mocked test added; no live key tested. [Official Models API](https://openrouter.ai/docs/api_reference/models) |
| Groq | OpenAI-compatible Chat and Responses | Bearer API key | `/openai/v1/models` | Existing fallback and gateway profile; model-specific limits still apply |
| DeepSeek | OpenAI-compatible Chat `/chat/completions` | Bearer API key | `/models` | Documented catalog and explicit input/output modalities supported; live auth untested |
| Cloudflare Workers AI | Account-scoped OpenAI-compatible `/ai/v1/chat/completions` | Bearer API token + account ID in URL | Account/model catalog APIs are separate | Existing fallback and account-bound gateway settings; CI passed, account-specific live verification remains |
| Cohere | Native v2 Chat `/v2/chat` | Bearer API key | `/v1/models` (paginated) | Catalog filters documented chat endpoint; live auth untested |
| Vaaya AI | OpenAI-compatible Chat, Responses, embeddings at documented `/api/llm/v1` | Bearer key | Provider-specific catalog documented | Gateway profile added; model catalog is not an assumed `/models` route; paid usage requires explicit user action |
| Sybil AI | OpenAI-compatible Chat `/v1/chat/completions` | Bearer key | `/v1/models` | Gateway profile added; live access untested |
| Gonka Broker | OpenAI-compatible Chat; documented Anthropic-compatible route | Bearer key | Broker-specific catalog | Docs verified; preset not yet added; broker service is distinct from local Gonka deployment |
| NVIDIA NIM | Official hosted Chat endpoint and self-hosted OpenAI-compatible NIM API | Bearer API key (hosted) or deployment configuration | Hosted `/v1/models`; deployed service varies | Hosted catalog enabled; self-hosted endpoint remains user-configured |
| Alibaba Qwen / Model Studio | OpenAI-compatible Chat | API key; workspace and region-specific URL | Region/workspace dependent | Docs verified; no global URL preset; require explicit region/workspace configuration |
| Mistral AI | Native Chat and OpenAI-compatible Chat preview | Bearer API key | `/v1/models` | Gateway profile added; OpenAI-compatible interface is documented as preview |
| Cerebras | OpenAI-compatible Chat `/v1/chat/completions` | Bearer API key | `/v1/models` | Documented model discovery enabled; live access untested |
| Together AI | OpenAI-compatible Chat `/v1/chat/completions` | Bearer API key | Provider catalog documented | Gateway profile added; no catalog endpoint guessed |
| Fireworks AI | OpenAI-compatible Chat `/inference/v1/chat/completions` | Bearer API key | Provider model catalog | Gateway profile added; no catalog endpoint guessed |
| Hugging Face Inference Providers | OpenAI-compatible Chat at `router.huggingface.co/v1` | Fine-grained HF token | Inference Provider catalog; model IDs may include provider suffix | Gateway profile added; routing/cost is provider/model-specific |
| SambaNova | OpenAI-compatible Chat `/v1/chat/completions` | Bearer API key | `/v1/models` | Documented hosted catalog enabled; live access untested |
| xAI | OpenAI Responses API `/v1/responses` | Bearer API key | `/v1/models` | Gateway Responses profile added; live access untested |

## Unverified brands and generic custom targets

| Requested name | Status | Handling |
|---|---|---|
| PiRouter | UNVERIFIED | No official docs with a stable API endpoint, auth contract, and catalog were verified. Do not add a preset. |
| Arka AI | UNVERIFIED | Brand/API identity was ambiguous; no endpoint or key pattern guessed. Use Custom only after operator verifies documentation. |
| Spro AI | UNVERIFIED | No official API contract verified. Do not add a preset. |
| Custom AI Provider | Generic protocol only | Explicit endpoint, protocol, auth and model must be supplied by the user; this is not a provider preset. |
| Local/self-hosted OpenAI-compatible | Generic protocol only | User-supplied endpoint/model. Explicitly enabled HTTP is limited to literal loopback addresses; other hosts require HTTPS. Credentials remain origin-bound. Source CI passed; device verification remains. |

The gateway registry currently contains 18 fixed, documentation-verified profiles for OpenAI Chat, Gemini, Anthropic, OpenRouter, Groq, DeepSeek, Cloudflare Workers AI, Cohere, Vaaya, Sybil, xAI Responses, Mistral, Cerebras, Together, Fireworks, Hugging Face, SambaNova and NVIDIA NIM. Alibaba requires a user-selected workspace/region URL; Gonka Broker uses independent broker URLs; these must not be hardcoded as one provider host. OpenRouter and DeepSeek supply explicit input/output modalities for conservative text/vision tags; Cohere's documented endpoint list identifies chat models. Custom catalogs can map only explicit JSON paths and exact gateway capability names. Other catalogs do not yet have verified model-level capability mapping; PDF/structured-output routing remains unclaimed until exact metadata or validation exists.

Local API-key hints are limited to verified recognizable shapes: OpenRouter's `sk-or-v1-` form, Vaaya's `vaaya_sk_` form, Groq's `gsk_` examples, and Hugging Face's `hf_` token form. These hints only preselect a provider in settings; they do not authenticate a key or trigger network traffic. All other/ambiguous keys remain manual.

## Official documentation references

- [OpenAI Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create), [Responses migration and `/v1/responses`](https://developers.openai.com/api/docs/guides/migrate-to-responses?api-mode=responses.html)
- [Gemini API reference](https://ai.google.dev/api/generate-content), [Gemini model list](https://aistudio.google.com/api-reference/models/list-models)
- [Anthropic Messages](https://docs.anthropic.com/en/api/messages), [Anthropic model list](https://platform.claude.com/docs/en/api/models/list)
- [OpenRouter authentication](https://openrouter.ai/docs/api_reference/authentication), [OpenRouter models](https://openrouter.ai/docs/api_reference/models)
- [Groq OpenAI compatibility](https://console.groq.com/docs/openai), [Groq models API](https://console.groq.com/docs/models)
- [DeepSeek chat](https://api-docs.deepseek.com/api/create-chat-completion), [DeepSeek auth](https://api-docs.deepseek.com/api/deepseek-api/), [DeepSeek model list](https://api-docs.deepseek.com/api/list-models/)
- [Cloudflare Workers AI OpenAI-compatible endpoints](https://developers.cloudflare.com/workers-ai/configuration/open-ai-compatibility/)
- [Cohere v2 Chat](https://docs.cohere.com/v2/reference/chat), [Cohere model list](https://docs.cohere.com/reference/list-models)
- [Vaaya LLM API](https://vaaya.ai/docs/reference/llm), [Vaaya authentication](https://vaaya.ai/docs/reference/authentication)
- [Sybil getting started](https://docs.sybil.com/guides/getting-started)
- [Gonka Broker quickstart](https://gonka.ai/docs/developer/quickstart/)
- [NVIDIA NIM API reference](https://docs.nvidia.com/nim/large-language-models/reference/api-reference), [NVIDIA hosted catalog](https://docs.nvidia.com/nim-operator/guardrail.html)
- [Alibaba Model Studio OpenAI-compatible Chat](https://help.aliyun.com/en/model-studio/qwen-api-via-openai-chat-completions)
- [Mistral OpenAI-compatible Chat](https://docs.mistral.ai/inference/conversations/chat-completion)
- [Cerebras authentication](https://inference-docs.cerebras.ai/api-reference/authentication), [Cerebras model list](https://inference-docs.cerebras.ai/api-reference/models/list-models)
- [Together AI Chat](https://docs.together.ai/docs/inference/chat/overview)
- [Fireworks OpenAI compatibility](https://docs.fireworks.ai/tools-sdks/openai-compatibility)
- [Hugging Face Chat Completion](https://huggingface.co/docs/inference-providers/en/tasks/chat-completion)
- [SambaNova Chat Completions](https://docs.sambanova.ai/docs/api-reference/chat-completions/create-chat-based-completion), [SambaNova model list](https://docs-prod.sambanova.ai/docs/api-reference/endpoints/model-list)
- [xAI API reference](https://api.x.ai/docs/)
