"""A local lesson in handling a repeated CSV upload. Run with one Uvicorn worker."""

from hashlib import sha256

from fastapi import FastAPI, HTTPException, UploadFile


def decide_upload(saved, incoming):
    """Compare two fingerprints for the same scan."""
    if saved is None:
        return "save"
    if saved == incoming:
        return "reuse"
    return "conflict"


app = FastAPI(title="CSV upload lesson")
fingerprints: dict[str, str] = {}


@app.post("/scans/{scan_id}/csv")
async def upload_csv(scan_id: str, file: UploadFile):
    limit = 1024 * 1024
    content = await file.read(limit + 1)
    if len(content) > limit:
        raise HTTPException(413, "Choose a file under or equal to 1 MiB")

    incoming = sha256(content).hexdigest()
    decision = decide_upload(fingerprints.get(scan_id), incoming)
    if decision == "conflict":
        raise HTTPException(409, "This scan already has a different file")
    if decision == "save":
        fingerprints[scan_id] = incoming
    return {"scan_id": scan_id, "decision": decision, "fingerprint": incoming}
