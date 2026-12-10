# Security

## Project status

Seekspan is at the Flutter starter stage. There is no supported product release. Reports may concern the current repository or a design flaw in the proposed peer protocol. Identify which one the report affects so the maintainer can update the code or design accordingly.

## Report a concern privately

Use **Report a vulnerability** in the repository's GitHub security area if the button is available. If the repository has no private reporting button, open a public issue containing only a request for a private contact channel. Wait for that channel before sending sensitive details. [GitHub private reporting guide](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/report-privately)

In the private report, include the affected commit or document section, platform, expected access boundary and observed behavior or design concern. Describe the impact using synthetic filenames and test devices. Omit private keys, device credentials, personal files and identifying paths. Coordinate disclosure privately with the maintainer.

## Security design under review

Discovery reveals a candidate LAN endpoint. The proposed design requires verification of both device identities and an explicit share grant before a peer can see file metadata or retrieve bytes. A local root selection gives the scanner access to that root. The user controls sharing separately for each peer.

The [threat model](docs/THREAT_MODEL.md) describes the exposure from a compromised or formerly authorized peer. The [protocol draft](docs/PROTOCOL.md) defines the proposed pairing, access checks, revocation and transfer behavior. Treat those controls as acceptance criteria for future implementation.
