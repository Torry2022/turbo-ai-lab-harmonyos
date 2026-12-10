"""Measure streamed Turbo API output from the machine that receives it."""
import argparse
import json
import math
import os
import time
import urllib.error
import urllib.request


def summarize(values):
    if not values:
        return None
    ordered = sorted(values)

    def percentile(fraction):
        return ordered[math.ceil(len(ordered) * fraction) - 1]

    return {
        "count": len(ordered),
        "meanMs": sum(ordered) / len(ordered),
        "p50Ms": percentile(0.50),
        "p95Ms": percentile(0.95),
        "p99Ms": percentile(0.99),
        "maxMs": ordered[-1],
    }


def read_stream(response, start):
    chunks = []
    record_id = None
    usage = None
    reason = None
    completed = False
    data = []
    for line in response:
        line = line.decode("utf-8").rstrip("\r\n")
        if line.startswith("data:"):
            data.append(line[5:].lstrip(" "))
        if line or not data:
            continue
        received = (time.perf_counter_ns() - start) / 1_000_000
        event = "\n".join(data)
        data.clear()
        if event == "[DONE]":
            completed = True
            break
        message = json.loads(event)
        if "error" in message:
            raise ValueError("The service returned a generation error")
        record_id = message.get("id", record_id)
        if message.get("usage"):
            usage = message["usage"]
        for choice in message.get("choices", []):
            delta = choice.get("delta", {})
            reason = choice.get("finish_reason") or reason
            if any((delta.get(key) or "").strip() for key in ("content", "reasoning_content")):
                chunks.append(received)
    if not completed or reason is None:
        raise ValueError("The response ended before the completion event")
    return record_id, usage, reason, chunks


def measure(base_url, model, prompt, max_tokens, api_key, trace, timeout):
    headers = {"Content-Type": "application/json", "Accept": "text/event-stream"}
    if api_key:
        headers["Authorization"] = "Bearer " + api_key
    if trace:
        headers["X-Turbo-Performance-Trace"] = "1"
    body = {
        "model": model, "messages": [{"role": "user", "content": prompt}],
        "stream": True, "stream_options": {"include_usage": True},
        "max_tokens": max_tokens, "temperature": 0,
    }
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    request = urllib.request.Request(
        base_url + "/v1/chat/completions", json.dumps(body).encode("utf-8"), headers,
    )
    start = time.perf_counter_ns()
    with client.open(request, timeout=timeout) as response:
        request_id, usage, reason, chunks = read_stream(response, start)
    done = (time.perf_counter_ns() - start) / 1_000_000
    tokens = usage.get("completion_tokens") if usage else None
    first = chunks[0] if chunks else None
    output_time = None
    if first is not None and isinstance(tokens, int) and tokens > 1:
        output_time = (done - first) / (tokens - 1)
    report = {
        "method": "api_sse_client_v2", "requestId": request_id, "finishReason": reason,
        "inputTokens": usage.get("prompt_tokens") if usage else None,
        "outputTokens": tokens, "apiTtftMs": first, "apiRequestTotalMs": done, "apiEstimatedTpotMsPerToken": output_time,
        "apiOutputTokensPerSec": 1000 / output_time if output_time else None,
        "apiOutputTailMs": done - chunks[-1] if chunks else None,
        "apiContentChunkIcl": summarize([right - left for left, right in zip(chunks, chunks[1:])]),
        "apiContentChunkTimesMs": chunks,
    }
    if trace and request_id:
        query = urllib.request.Request(base_url + "/turbo/runtime", headers=headers)
        try:
            with client.open(query, timeout=timeout) as response:
                runtime = json.load(response)
            metrics = (runtime.get("lastChatGeneration") or {}).get("perfMetrics") or {}
            timing = metrics.get("outputTiming") or {}
            if timing.get("responseId") == request_id:
                report["serverTiming"] = timing
                report["outputTokensEstimated"] = metrics.get("tokensEstimated", False)
            else:
                report["serverTimingStatus"] = "request_id_mismatch"
        except (OSError, ValueError):
            report["serverTimingStatus"] = "unavailable"
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-url", required=True, help="Server origin, without /v1")
    parser.add_argument("--model", default="", help="Model ID, or omit to use the loaded model")
    parser.add_argument("--prompt", default="Explain how public libraries serve their communities.")
    parser.add_argument("--max-tokens", type=int, default=64)
    parser.add_argument("--timeout", type=float, default=180)
    parser.add_argument("--trace", action="store_true", help="Collect the matching server and native trace")
    args = parser.parse_args()
    if args.max_tokens <= 0 or args.timeout <= 0:
        parser.error("max-tokens and timeout must be positive")
    if not args.base_url.startswith(("http://", "https://")):
        parser.error("base-url must start with http:// or https://")
    try:
        result = measure(args.base_url.rstrip("/"), args.model, args.prompt,
                         args.max_tokens, os.environ.get("TURBO_API_KEY"), args.trace, args.timeout)
    except urllib.error.HTTPError as error:
        parser.exit(1, f"HTTP {error.code}\n")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
