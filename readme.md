# APEX GenAI Proxy Integration

A lightweight PL/SQL + ORDS proxy that allows Oracle APEX’s **low-code GenAI chat widgets** to connect with **third-party LLMs** (e.g., Anthropic Claude, OCI Generative AI, Gemini, Mistral) that are **not natively supported**.

## Features
- Works with **APEX GenAI Dynamic Actions** without modifying the chat widget.
- Translates **OpenAI API payloads** to target LLM API formats and back.
- Supports **APEX_WEB_SERVICE** for outbound HTTPS.
- Uses **native JSON (JSON_OBJECT_T / JSON_ARRAY_T)** for parsing.
- Model-agnostic — easily adapt to any LLM REST API.
- Keeps API keys under **your control** (no third-party routers needed).

## How It Works
1. APEX widget sends OpenAI-style request → ORDS proxy endpoint.
2. Proxy transforms request → sends to target AI API.
3. API responds → Proxy maps back to OpenAI format.
4. APEX widget displays the reply.

## Disclaimer
This code is for **knowledge sharing and demonstration** purposes only.  
Only use in environments where external LLM integrations are explicitly permitted and comply with your organization’s policies.
