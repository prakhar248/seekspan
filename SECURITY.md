# Security

## Project status

Seekspan implements local indexing, manual and QR pairing, authenticated connectivity checks, live filename search and verified single-file retrieval on Windows and Android. There is no supported product release. Reports may concern the current repository or a design flaw in the proposed peer protocol. Identify which one the report affects so the maintainer can update the code or design accordingly.

## Image text

Image text is opt-in per root. A filename grant alone does not authorize excerpts. Granting image search can reveal document contents through repeated queries without downloading the file. Keep untrusted images out of indexed folders. Decoders and Tesseract execute inside the application process. The SQLite database, WAL and backups can contain plaintext. See [OCR risks and cleanup](docs/THREAT_MODEL.md#image-text).

## Report a concern privately

Use **Report a vulnerability** in the repository's GitHub security area if the button is available. If the repository has no private reporting button, open a public issue containing only a request for a private contact channel. Wait for that channel before sending sensitive details. [GitHub private reporting guide](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/report-privately)

In the private report, include the affected commit or document section, platform, expected access boundary and observed behavior or design concern. Describe the impact using synthetic filenames and test devices. Omit private keys, device credentials, personal files, identifying paths, QR screenshots, pairing tokens, proofs and captured frames. Coordinate disclosure privately with the maintainer.

## Security design under review

Use a controlled private network. Verify both complete public-key fingerprints directly on the devices before approving. Treat a photographed or shared code as compromised. Cancel and refresh it, check both trusted lists, and revoke unexpected entries on each device. Camera access is optional. Devices starts offline and manual fingerprint pairing remains available.

Discovery provides unverified addresses. A provisional QR pin is limited to proof of an invitation over mutual TLS. Pairing alone allows a connection check. Each source must separately authorize metadata search and file retrieval per registration. Local folder registration grants no peer access. A search grant permits enumeration and a retrieval grant permits copying. Recipients can retain earlier results and downloads.

Changes through Seekspan interrupt affected sends before the next application write. Android can leave an open descriptor readable after losing its grant. The [measured limits](docs/SECURITY_AUDIT.md#android-grant-loss) apply to admission during a running transfer. Transport buffers and prior disclosures cannot be recalled. External review is still needed before sharing personal data.

Read the [threat model](docs/THREAT_MODEL.md#qr-pairing), [wire contract](docs/PROTOCOL.md#qr-bootstrap-v1) and [withdrawal and recovery rules](docs/adr/0008-production-pairing.md).
