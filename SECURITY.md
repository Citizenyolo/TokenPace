# Security Policy

## Supported Versions
Currently, only the latest `main` branch of TokenPace is supported with security updates.

## Reporting a Vulnerability
If you discover a security vulnerability within TokenPace, please open an Issue
marked as `Security` or contact the repository owner directly.
Do not include credentials or conversation data in public vulnerability reports.

## Data and execution boundaries

TokenPace has no direct HTTP client, but executes your authenticated Agy CLI for
quota retrieval; that CLI can contact upstream services. The host application is
unsandboxed and publishes quota into the sandboxed widget's container. Relevant
boundaries include the local CLI executable and authentication, installer/signing,
container access and cached quota data. The owner-only cache can include the
Google account email shown by the widget. TokenPace extracts it from the current
Agy invocation and does not persist the raw CLI diagnostic stream. A read
requires a manual request. The host never reads conversation directories. See the
[data flow and storage guide](docs/architecture.md#data-flow-and-storage).
