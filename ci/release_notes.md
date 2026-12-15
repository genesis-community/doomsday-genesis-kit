<!--- Release Notes for v1.1.1 -- Do not move --->
## Doomsday kit 1.1.1

This release fixes one defect. Doomsday could not reach a BOSH-deployed Vault or OpenBAO server whose address carries no port.

### Breaking changes

There are none. You don't need to change any environment file or parameter to take this release. After you redeploy, Doomsday restarts with the corrected vault addresses.

### Genesis minimum

This kit needs Genesis 3.1.0 or later, the same as 1.1.0.

### BOSH releases the kit pins

The kit pins one release, doomsday 0.9.8. It does not pin the stemcell version, so it uses the latest stemcell of the configured OS unless you set `stemcell_version`.

### Fixes

The vault and openbao kits record an https address without a port in their exodus data, and those servers listen on 443. Doomsday's vault client dials port 8200 when an address names no port, so it could not connect, failed its first authentication, and exited every time it started.

The blueprint hook now writes each vault backend address with its scheme's default port, which is 443 for https, 80 for http, and 443 for an address with no scheme, since Doomsday treats that as https. This covers the BOSH-deployed Vault and OpenBAO backends read from exodus and the external vault backends named in the vault prefixes. The hook handles the awkward cases as well. It keeps an address that already names a port, and it keeps any path or trailing slash. It trims surrounding whitespace, and it handles bracketed IPv6 literals and addresses that carry user information. It leaves an address with a malformed scheme, such as `https:/host`, exactly as written. When the hook can't read an address at all, it writes the vault operator as it did before, so the merge fails on the missing value, and an exodus record with no address is skipped with a warning.
