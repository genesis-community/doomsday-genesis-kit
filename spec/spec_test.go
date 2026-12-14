package spec_test

import (
	"os"
	"path/filepath"
	"runtime"

	. "github.com/genesis-community/testkit/v2/testing"
	. "github.com/onsi/ginkgo/v2"
	. "github.com/onsi/gomega"
)

var _ = BeforeSuite(func() {
	_, filename, _, _ := runtime.Caller(0)
	KitDir, _ = filepath.Abs(filepath.Join(filepath.Dir(filename), "../"))

	// The blueprint hook lists deployments through the bosh CLI, so put a
	// stand-in ahead of any real binary on the PATH.
	stubDir := filepath.Join(filepath.Dir(filename), "bin")
	// A proxy setting makes genesis skip its raw TCP probe of the director
	// and ask the stand-in instead.
	os.Setenv("BOSH_ALL_PROXY", "socks5://127.0.0.1:1")
	os.Setenv("PATH", stubDir+string(os.PathListSeparator)+os.Getenv("PATH"))
})

var _ = Describe("Doomsday Kit", func() {

	Describe("Doomdsay", func() {
		Test(Environment{
			Name:        "base",
			CloudConfig: "aws",
			CPI:         "aws",
		})
		Test(Environment{
			Name:        "base-all-params",
			CloudConfig: "aws",
			CPI:         "aws",
		})
		Test(Environment{
			Name:        "base-stackit",
			CloudConfig: "stackit",
			CPI:         "stackit",
		})
		Test(Environment{
			Name:        "base-stackit-all-params",
			CloudConfig: "stackit",
			CPI:         "stackit",
		})
	})

	Describe("ocfp", func() {
		Test(Environment{
			Name:        "custom-mounts-mgmt",
			CloudConfig: "aws-custom-mounts-mgmt",
			CPI:         "aws",
		})
		Test(Environment{
			Name:        "vaults-mgmt",
			CloudConfig: "aws-vaults-mgmt",
			CPI:         "aws",
			// The vaults-stale deployment has no doomsday approle in its
			// exodus data, so it is skipped with a warning naming it.
			OutputMatchers: OutputMatchers{
				GenesisManifest: And(
					MatchRegexp(`Not monitoring the \S*vaults-stale\S* vault deployment`),
					ContainSubstring("doomsday_approle_secret"),
					// The vaults-nourl deployment has no url, so it is
					// skipped rather than given a backend without an address.
					MatchRegexp(`Not monitoring the \S*vaults-nourl\S* openbao deployment: its exodus data at\s+\S*/secret/exodus/vaults-nourl/openbao\S* has no \S*url\S*\.`),
					HaveSuffix("exited with: 0\n"),
				),
			},
		})
		Test(Environment{
			Name:        "fallback-mgmt",
			CloudConfig: "aws-fallback-mgmt",
			CPI:         "aws",
			// The external vault named in the vault prefixes has no url, so
			// the hook writes the vault operator and the merge fails on it.
			OutputMatchers: OutputMatchers{
				GenesisCheck: And(
					ContainSubstring("backends.fallback-ext-vault.properties.address: secret /secret/fallback/mgmt/doomsday/vault:url not found"),
					ContainSubstring("exited with: 1\n"),
				),
				GenesisManifest: And(
					ContainSubstring("backends.fallback-ext-vault.properties.address: secret /secret/fallback/mgmt/doomsday/vault:url not found"),
					ContainSubstring("exited with: 1\n"),
				),
			},
		})
	})

	Describe("resolute", func() {
		Test(Environment{
			Name:        "resolute",
			CloudConfig: "aws",
			CPI:         "aws",
		})
		Test(Environment{
			Name:        "resolute-mgmt",
			CloudConfig: "aws-resolute-mgmt",
			CPI:         "aws",
		})
		Test(Environment{
			Name:        "resolute-wrong-stemcell-os",
			CloudConfig: "aws",
			CPI:         "aws",
			OutputMatchers: OutputMatchers{
				GenesisAddSecrets: ContainSubstring("stemcell os to"),
				GenesisCheck:      ContainSubstring("stemcell os to"),
				GenesisManifest:   ContainSubstring("stemcell os to"),
			},
		})
		Test(Environment{
			Name:        "resolute-stemcell-without-feature",
			CloudConfig: "aws",
			CPI:         "aws",
			OutputMatchers: OutputMatchers{
				GenesisAddSecrets: ContainSubstring("Enable the feature and remove that parameter"),
				GenesisCheck:      ContainSubstring("Enable the feature and remove that parameter"),
				GenesisManifest:   ContainSubstring("Enable the feature and remove that parameter"),
			},
		})
	})
})
