#!/usr/bin/env perl
# Unit coverage for the role hooks/addon-setup-approle~ar.pm writes.
#
# The openbao and vault kits create the same doomsday role after a deploy and
# keep its login in their exodus data, which is what the manifest gives
# Doomsday for that vault. Deleting a role changes its role ID and drops its
# secret IDs, so an addon that deletes it first breaks that login, and
# Doomsday then exits at startup. The fake vault here keeps the two rules of a
# real one that matter: a write to a role that exists keeps its role ID and
# its secret IDs, and a delete loses both.
#
# Requires the real genesis Perl library on GENESIS_LIB or ~/.genesis/lib,
# same as the hook itself expects.

use v5.20;
use warnings;
use FindBin;
use Test::More;

require "$FindBin::Bin/../hooks/addon-setup-approle~ar.pm";

package FakeVault {
	sub new { bless {roles => {}, stored => {}, minted => 0}, shift }
	sub query {
		my ($self, @cmd) = @_;
		shift @cmd if $cmd[0] eq 'vault';
		my $line = join(' ', @cmd);
		my ($out, $rc) = ('', 0);
		if ($line =~ m{^policy write}) {
			$out = 'Success! Uploaded policy: doomsday';
		} elsif ($line =~ m{^delete auth/approle/role/(\S+)$}) {
			delete $self->{roles}{$1};
		} elsif ($line =~ m{^write -field=secret_id -f auth/approle/role/(\S+)/secret-id$}) {
			$out = 'secret-'.++$self->{minted};
			$self->{roles}{$1}{secrets}{$out} = 1;
		} elsif ($line =~ m{^write auth/approle/role/(\S+) (.*)$}) {
			$self->{roles}{$1}{id} //= 'role-'.++$self->{minted};
			$self->{roles}{$1}{set} = $2;
		} else {
			die "the fake vault does not know: $line";
		}
		return wantarray ? ($out, $rc, '') : $out;
	}
	sub get { $_[0]{roles}{$_[1] =~ m{^auth/approle/role/([^/]+)/role-id:role_id$} ? $1 : die $_[1]}{id} }
	sub set { $_[0]{stored}{"$_[1]:$_[2]"} = $_[3] }
	sub logs_in { my ($self, $id, $secret) = @_; my $r = $self->{roles}{doomsday}; $r && $r->{id} eq $id && $r->{secrets}{$secret} }
}

package FakeEnv { sub secrets_base { '/secret/lab/mgmt/doomsday/' } }

package main;

my $pkg = 'Genesis::Hook::Addon::Doomsday::SetupApprole';
$ENV{GENESIS_SECRETS_MOUNT} = '/secret/';
$ENV{GENESIS_EXODUS_MOUNT}  = '/secret/exodus/';

sub setup {
	my ($vault, @roles) = @_;
	no strict 'refs';
	no warnings qw(redefine once);
	local *{"${pkg}::vault"}        = sub { $vault };
	local *{"${pkg}::env"}          = sub { bless {}, 'FakeEnv' };
	local *{"${pkg}::_match_mount"} = sub { ['/secret/', '', 2] };
	local *{"${pkg}::info"}         = sub { };
	return (bless {non_interactive => 1}, $pkg)->_setup_doomsday_approle(\@roles);
}

my $AT = '/secret/lab/mgmt/doomsday/vault';

subtest 'a role that another kit made keeps its login' => sub {
	my $vault = FakeVault->new;
	$vault->query(qw(vault write auth/approle/role/doomsday policies=doomsday));
	my $id     = $vault->get('auth/approle/role/doomsday/role-id:role_id');
	my $secret = $vault->query(qw(vault write -field=secret_id -f auth/approle/role/doomsday/secret-id));

	ok(setup($vault, 'doomsday'), 'the addon sets the role up');
	ok($vault->logs_in($id, $secret), "the other kit's login still works");
	is($vault->{stored}{"$AT:approle_id"}, $id, 'and the addon stores the same role ID');
	ok($vault->logs_in(@{$vault->{stored}}{"$AT:approle_id", "$AT:approle_secret"}), 'with a secret ID that works too');
	like($vault->{roles}{doomsday}{set}, qr/\btoken_policies=doomsday\b/, 'and the role has the settings of the addon');
};

subtest 'a role that nobody made yet is created' => sub {
	my $vault = FakeVault->new;
	ok(setup($vault), 'the addon sets the role up');
	ok($vault->logs_in(@{$vault->{stored}}{"$AT:approle_id", "$AT:approle_secret"}), 'and the login it stores works');
};

done_testing;
