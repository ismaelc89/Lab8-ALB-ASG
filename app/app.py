import urllib.request
from fastapi import FastAPI
from fastapi.responses import HTMLResponse
from html import escape

app = FastAPI(title="Python Demo App")
APP_VERSION = "1"


def _metadata(path: str) -> str:
    try:
        token_request = urllib.request.Request(
            "http://169.254.169.254/latest/api/token",
            method="PUT",
            headers={"X-aws-ec2-metadata-token-ttl-seconds": "21600"},
        )
        with urllib.request.urlopen(token_request, timeout=2) as response:
            token = response.read().decode()

        metadata_request = urllib.request.Request(
            f"http://169.254.169.254/latest/meta-data/{path}",
            headers={"X-aws-ec2-metadata-token": token},
        )
        with urllib.request.urlopen(metadata_request, timeout=2) as response:
            return response.read().decode()
    except Exception:
        return "unavailable"

@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/", response_class=HTMLResponse)
def index():
    instance_id = escape(_metadata("instance-id"))
    private_ip = escape(_metadata("local-ipv4"))
    az = escape(_metadata("placement/availability-zone"))

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>Python Demo App</title>
  <style>
    body  {{ font-family: sans-serif; max-width: 600px; margin: 80px auto; color: #222; }}
    h1    {{ color: #d35400; }}
    table {{ border-collapse: collapse; width: 100%; margin-top: 24px; }}
    td    {{ padding: 10px 14px; border-bottom: 1px solid #eee; }}
    td:first-child {{ font-weight: bold; width: 180px; }}
    .note {{ margin-top: 32px; font-size: 0.85em; color: #888; }}
  </style>
</head>
<body>
  <h1>Python App — Cloud Engineer Exercise</h1>
  <p>Application is running. Each refresh may hit a different instance.</p>

  <table>
    <tr><td>Instance ID</td><td>{instance_id}</td></tr>
    <tr><td>Private IP</td><td>{private_ip}</td></tr>
    <tr><td>Availability Zone</td><td>{az}</td></tr>
    <tr><td>Port</td><td>8080</td></tr>
    <tr><td>App version</td><td>{APP_VERSION}</td></tr>
  </table>

  <p class="note">
    Tip: if the AZ never changes across refreshes, the Auto Scaling Group
    is deployed in a single AZ — that is one of the bugs to fix.
  </p>
</body>
</html>"""
