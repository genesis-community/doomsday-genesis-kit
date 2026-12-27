<!--- Release Notes for v1.1.3 -- Do not move --->
## Doomsday kit 1.1.3

This release moves the kit to Doomsday 0.9.10, which finds certificates that earlier releases missed. It also fixes the `setup-approle` addon.

### Breaking changes

There are none. You don't need to change any environment file or parameter to take this release. Redeploy to run the new server. Doomsday may then list certificates it was missing, so expect new entries.

### Genesis minimum

This kit needs Genesis 3.1.0 or later, the same as 1.1.2.

### BOSH releases the kit pins

The kit pins one release, doomsday 0.9.10, up from 0.9.9. It does not pin the stemcell version, so it uses the latest stemcell of the configured OS unless you set `stemcell_version`.

### Fixes

Doomsday now reads Vault and OpenBao values that are not strings. One boolean or number anywhere under the base path used to fail the whole backend, so none of its certificates were listed.

Doomsday again finds certificates that are nested in a YAML or JSON value. Doomsday 0.9.6 through 0.9.9 skipped them without an error.

The `setup-approle` addon now keeps the `doomsday` AppRole when it exists. It used to delete the role first, which broke the login that the openbao and vault kits store for the same role, and Doomsday then exited at startup. If the addon has already broken that login, redeploy the OpenBao or Vault deployment and then Doomsday.
