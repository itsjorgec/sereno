---
title: HTTP Request
description: Calls an HTTP endpoint and emits the response.
section: Actions
order: 4
---

# HTTP Request

Calls a web address and passes the response on. Use it to read a weather service, post to a chat webhook, or call
any API. This is one of the few steps that sends data off your Mac, and it sends only what you put in it.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Method | `method` | `GET` | `GET`, `POST`, `PUT`, `PATCH`, `DELETE` or `HEAD`. |
| Request URL | `url` | (required) | An `http` or `https` address. May contain templates. |
| Query parameters | `query` | none | Added to the URL as `?name=value`. |
| Headers | `headers` | none | Values may be templates, such as `Bearer {{ credentials.weather_key }}`. |
| Body type | `content_type` | `json` | How the body is sent: `json`, `form` or `raw`. |
| Body | `body` | none | JSON for `json`, an object for `form`, text for `raw`. Strings may be templates. |
| Follow redirects | `follow_redirects` | `true` | Never to a different scheme, host or port, so your headers stay with the host you named. |
| Fail on status | `fail_on_status` | never | `"4xx,5xx"` or exact codes such as `"404"`. Without it, a non-2xx answer is a normal output. |
| Allow insecure TLS | `insecure_tls` | `false` | Accept invalid certificates. The inspector warns. |

## Credentials

Store an API key or token in **Credentials** (in the sidebar), then use it by name: `{{ credentials.<name> }}`, in
a header, a query parameter or the body. The value is filled in only at the moment the request is sent. Run
history and the inspector show `•••• (credentials.<name>)` instead of the value, and exports carry only the name.
See [Security](../security.md#secrets).

An OAuth 2.0 credential (for Gmail and similar) refreshes its token by itself. The
[Gmail guide](../google-oauth.md) walks through one.

## What it emits

```json
{ "status": 200, "headers": { "content-type": "application/json" }, "body": { "current": { "temperature_2m": 7.4 } },
  "duration_ms": 182 }
```

`body` is parsed when the answer is JSON, else it is text. Read it with `{{ <slug>.body.current.temperature_2m }}`.

## Example

Every morning, read the outside temperature from a public weather service (no key needed) and show it:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "morning_temperature",
    "name": "Morning temperature",
    "description": "At 7:00, fetches the outside temperature and shows it in a notification.",
    "tags": ["weather"]
  },
  "actions": [
    {
      "slug": "at_seven",
      "type": "schedule",
      "name": "Every day at 7:00",
      "config": { "mode": "daily_at", "expression": "07:00" },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "fetch_weather",
      "type": "http_request",
      "name": "Fetch weather",
      "config": {
        "method": "GET",
        "url": "https://api.open-meteo.com/v1/forecast",
        "query": { "latitude": 40.4, "longitude": -3.7, "current": "temperature_2m" },
        "fail_on_status": "4xx,5xx",
        "on_error": "retry",
        "retry": { "count": 2, "backoff": "exponential" },
        "timeout_seconds": 15
      },
      "position": { "x": 550, "y": 200 }
    },
    {
      "slug": "show_it",
      "type": "notify",
      "name": "Show it",
      "config": {
        "title": "Outside now",
        "body": "{{ fetch_weather.body.current.temperature_2m | round: 1 }} °C"
      },
      "position": { "x": 550, "y": 340 }
    }
  ],
  "edges": [
    { "from": "at_seven", "port": "default", "to": "fetch_weather" },
    { "from": "fetch_weather", "port": "default", "to": "show_it" }
  ],
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Change the latitude and longitude to yours.

Related: [Transform](transform.md), [Condition](condition.md), [Webhook](webhook.md).
