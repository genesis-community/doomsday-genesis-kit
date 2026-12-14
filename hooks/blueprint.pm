package Genesis::Hook::Blueprint::Doomsday v1.1.0;

use v5.20;
use warnings;    # Genesis min perl version is 5.20

# Only needed for development
BEGIN { push @INC, $ENV{GENESIS_LIB} ? $ENV{GENESIS_LIB} : $ENV{HOME} . '/.genesis/lib' }
use parent qw(Genesis::Hook::Blueprint);

use Genesis qw/bail info warning error in_array mkdir_or_fail save_to_yaml_file/;

sub init {
	my $class = shift;
	my $obj = $class->SUPER::init(@_);
	$obj->check_minimum_genesis_version('3.1.0');

	# Initialize OCFP processing state
	$obj->{ops_dir} = $ENV{PREVIOUS_ENV}
		? ".genesis/cached/$ENV{PREVIOUS_ENV}/ops"
		: "ops";

	# Automatically detect explicit vault prefixes (replaces sharded-vault feature)
	$obj->{vault_prefixes} = $obj->env->vault->get($obj->env->secrets_base . 'vault/prefixes') // {};
	$obj->_assess_child_environments();

	return $obj;
}

sub perform {
	my ($self) = @_;

	# Add the base files
	$self->add_files(qw(
		manifests/doomsday.yml
		manifests/releases/doomsday.yml
	));

	if ($self->want_feature('ocfp')) {
		$self->validate_ocfp_features();
		return $self->process_ocfp_features();
	} else {
		$self->validate_classic_features();
		return $self->process_classic_features();
	}
}

sub validate_ocfp_features {
	my ($self) = @_;

	$self->validate_features(
		valid_features => [qw(
			ocfp tls lb userpass sharded-vault-paths resolute
		)]
	);
}


sub validate_classic_features {
	my ($self) = @_;

	$self->validate_features(
		valid_features => [qw(
			tls lb userpass sharded-vault-paths resolute
		)]
	);
}

sub process_classic_features {
	my ($self) = @_;

	# Process addon features
	$self->add_files_if_wants('tls', 'manifests/addons/tls.yml');
	$self->add_files_if_wants('lb', 'manifests/addons/lb.yml');
	$self->add_files_if_wants('userpass', 'manifests/addons/userpass.yml');

	# Process ops files
	$self->_process_ops_files();
	$self->_process_resolute();

	return $self->done();
}

sub process_ocfp_features {
	my ($self) = @_;

	# Process addon features (same as classic - these work with OCFP)
	$self->add_files_if_wants('tls', 'manifests/addons/tls.yml');
	$self->add_files_if_wants('lb', 'manifests/addons/lb.yml');
	$self->add_files_if_wants('userpass', 'manifests/addons/userpass.yml');

	# OCFP-specific processing
	$self->add_files('ocfp/ocfp.yml');
	$self->_process_ocfp_templates();
	$self->_process_ops_files();
	$self->_process_resolute();

	return $self->done();
}

# Ubuntu resolute stemcells (opt-in; the default stays ubuntu-noble).
# Called after every other fragment is added so that it overrides the
# stemcell os default in both the classic and the ocfp manifests.
sub _process_resolute {
	my ($self) = @_;

	if ($self->want_feature('resolute')) {
		my $stemcell_os = $self->env->lookup('params.stemcell_os', 'ubuntu-resolute');
		bail(
			"The #c{resolute} feature sets the stemcell os to ubuntu-resolute, but " .
			"the environment sets #c{params.stemcell_os} to #R{%s}.  " .
			"Remove that parameter.", $stemcell_os
		) if $stemcell_os ne 'ubuntu-resolute';
		$self->add_files('manifests/resolute.yml');
	} elsif ($self->env->lookup('params.stemcell_os', 'ubuntu-noble') eq 'ubuntu-resolute') {
		bail(
			"The environment sets #c{params.stemcell_os} to ubuntu-resolute " .
			"without the #c{resolute} feature.  Enable the feature and remove " .
			"that parameter."
		);
	}
}

sub _process_ops_files {
	my ($self) = @_;

    for my $feature ($self->features) {
        my $ops_file = "$self->{ops_dir}/${feature}.yml";
        if (-f $self->env->path($ops_file)) {
            $self->add_files($self->env->path($ops_file));
        }
    }
}

# OCFP Template Processing Methods {{{
sub _process_ocfp_templates {
	my ($self) = @_;

	# Ensure dynamic directory exists
	my $dynamic_dir = $self->kit->path('dynamic');
	mkdir_or_fail($dynamic_dir) unless -d $dynamic_dir;

	# Process BOSH director envs (Credhub, FQDNs)
	for my $env_name ($self->{bosh_envs}->@*) {
		$self->add_dynamic_credhub_config($env_name);
		$self->add_dynamic_fqdns_config($env_name);
	}

	# BOSH-deployed Vault and OpenBAO envs
	for my $vault_env (@{$self->{vault_envs} // []}) {
		$self->add_dynamic_vault_config(@$vault_env);
	}

	# External Vault envs
	for my $env_name (keys %{$self->{vault_prefixes}//{}}) {
		$self->add_dynamic_external_vault_config($env_name);
	}
	return;
}

sub _assess_child_environments {
	my ($self) = @_;
	$self->env->notify('assessing deployed environments...');
	push @{$self->{bosh_envs} //= []}, $self->env->name;

	# Get BOSH handle from environment
	my ($rows, $rc, $err) = $self->read_json_from_bosh('deployments');
	if ($rc) {
		info("[[ - >>#Yk{#E{warning} warning:} Could not determine child environments - only monitoring the current management environment");
	} else {
		for my $deployment (@$rows) {
			my $name = $deployment->{name};
			next unless $name;

			if ( $name =~ /^(.+)-bosh$/ ) {
				push @{$self->{bosh_envs}}, $1;
				info("[[  - >>including BOSH director environment '%s'", $1);

			}	elsif ( $name =~ /^(.+)-(vault|openbao)$/ ) {
				push @{$self->{vault_envs}}, [$1, $2];
				info("[[ - >>including %s environment '%s'", $2, $1);
			}
		}
	}
	return;
}

# ocfp_vault_path - a path under a bloc's OCFP configuration {{{
# The configuration sits under the environment's OCFP config mount, which
# defaults to config/ under the secrets mount, in a directory named for the
# bloc, which holds both its mgmt and ocf entries.
sub ocfp_vault_path {
	my ($self, $env_name, $sub_path) = @_;
	(my $mount = $self->_vault_mount_for($env_name, $self->env->ocfp_config_mount)) =~ s{/+$}{};
	return "${mount}/" . $self->_ocfp_bloc($env_name) . "/${sub_path}";
}

# }}}
# exodus_vault_path - a path under another deployment's exodus data {{{
sub exodus_vault_path {
	my ($self, $env_name, $sub_path) = @_;
	(my $mount = $self->_vault_mount_for($env_name, $self->env->exodus_mount)) =~ s{/+$}{};
	return "${mount}/${env_name}/${sub_path}";
}

# }}}
# _vault_mount_for - a mount, moved under an environment's vault prefix {{{
# An environment named in the vault prefixes keeps its data under that prefix
# in place of the secrets mount, so a mount under the secrets mount moves
# with it.  A mount outside the secrets mount is used as it is.
sub _vault_mount_for {
	my ($self, $env_name, $mount) = @_;
	my $prefix = $self->{vault_prefixes}{$env_name};
	return $mount unless defined($prefix);
	my $secrets_mount = $self->env->secrets_mount;
	return $mount unless index($mount, $secrets_mount) == 0;
	$prefix =~ s{/+$}{};
	return "${prefix}/" . substr($mount, length($secrets_mount));
}

# }}}
# _ocfp_bloc - the directory under the OCFP config mount for an environment {{{
# For this environment it comes from the OCFP config base, which honors
# ocfp.bloc and params.ocfp_vault_config_slug.  Any other environment is
# named the way Genesis names one without them, by dropping a trailing
# -mgmt or -ocf.
sub _ocfp_bloc {
	my ($self, $env_name) = @_;
	if ($env_name eq $self->env->name) {
		my $mount = $self->env->ocfp_config_mount;
		my $base  = $self->env->ocfp_config_base;
		my $type  = $self->env->ocfp_type;
		if ($type && index($base, $mount) == 0) {
			(my $slug = substr($base, length($mount))) =~ s{/+$}{};
			return $slug if $slug =~ s{/\Q$type\E$}{} && $slug ne '';
		}
	}
	return $env_name =~ s/-(mgmt|ocf)$//r;
}

# }}}

sub _vault_op {
	shift if ref($_[0]); # just in case it was called with $self->
	return '(( vault "'.$_[0].'" ))';
}

# _with_default_port - a vault address with its scheme's port made explicit {{{
# Doomsday's vault client connects to port 8200 when an address names no
# port, but a Vault or OpenBAO server behind an https url without a port
# listens on 443.  An address without a port gets 443 for https and 80 for
# http, and an address without a scheme gets 443, because Doomsday treats
# it as https.  Surrounding whitespace is dropped, and any path or trailing
# slash is kept.  An address that already names a port, uses another
# scheme, or cannot be parsed is returned unchanged.
sub _with_default_port {
	shift if ref($_[0]); # just in case it was called with $self->
	my ($address) = @_;
	return $address unless defined($address) && !ref($address);
	$address =~ s/^\s+|\s+$//g;

	my ($scheme, $authority, $rest);
	if ($address =~ m{^([A-Za-z][A-Za-z0-9+.-]*)://([^/?#]*)(.*)$}s) {
		($scheme, $authority, $rest) = ($1, $2, $3);
	} elsif ($address =~ m{^([^/?#:]*://)}) {
		return $address;
	} elsif ($address =~ m{^([^/?#]*)(.*)$}s) {
		($scheme, $authority, $rest) = (undef, $1, $2);
		# A scheme with a malformed separator, as in https:/host, is not a host
		return $address if $authority =~ m{^[A-Za-z][A-Za-z0-9+.-]*:$};
	}

	my $port = !defined($scheme)       ? 443
	         : lc($scheme) eq 'https'  ? 443
	         : lc($scheme) eq 'http'   ? 80
	         : undef;
	return $address unless defined($port);

	my ($userinfo, $host) = $authority =~ m{^(.*@)?(.*)$}s;
	$userinfo //= '';
	return $address if $host eq '';
	return $address if $host =~ m{^\[[^\]]*\]:\d+$} || $host =~ m{^[^\[\]:]+:\d+$};

	# An empty port, as in https://host:/, takes the default too
	(my $bare = $host) =~ s{:$}{};
	# A bare IPv6 address without brackets cannot carry a port
	return $address unless $bare =~ m{^\[[^\]]*\]$} || $bare !~ m{:};

	my $prefix = defined($scheme) ? "${scheme}://" : '';
	return "${prefix}${userinfo}${bare}:${port}${rest}";
}

# }}}
# _vault_address - a vault backend address with an explicit port {{{
# Reads the address from Vault so that _with_default_port can complete it.
# When the address cannot be read, the vault operator is returned instead,
# so that the merge fails on the missing value as it always has.  The
# operator is $fallback when given, and otherwise a vault operator on $path.
sub _vault_address {
	my ($self, $path, $fallback) = @_;
	my $address = $self->env->vault->get($path);
	return $fallback // _vault_op($path)
		unless defined($address) && !ref($address) && $address =~ /\S/;
	return _with_default_port($address);
}

# }}}

# Data Structure Creation Methods {{{
sub _create_credhub_content {
	my ($self, $env_name) = @_;

	return {
		instance_groups => [{
			name => 'doomsday',
			jobs => [{
				name => 'doomsday',
				properties => {
					backends => [
						'(( append ))', {
						type => 'credhub',
						name => "${env_name}-credhub",
						properties => {
							address  => $self->env->vault->get($self->exodus_vault_path($env_name,'bosh:credhub_url')),
							ca_certs => _vault_op($self->exodus_vault_path($env_name,'bosh:credhub_ca_cert')),
							insecure_skip_verify => $self->TRUE,
							auth => {
								grant_type    => 'client_credentials',
								client_id     => _vault_op($self->exodus_vault_path($env_name,'bosh:doomsday_client_id')),
								client_secret => _vault_op($self->exodus_vault_path($env_name,'bosh:doomsday_client_secret'))
							}
						}}]
				}
			}]
		}]
	};
}

# _create_vault_content - a backend for a BOSH-deployed Vault or OpenBAO {{{
# The vault and openbao kits create a read-only doomsday AppRole on every
# deploy and store it, with the server's url and ca, in that deployment's
# exodus data.  A deployment whose exodus data lacks any of them gets no
# backend, because the manifest could not be rendered without them.
sub _create_vault_content {
	my ($self, $env_name, $type) = @_;

	my $exodus = $self->exodus_vault_path($env_name, $type);
	my @missing = grep {!$self->env->vault->has($exodus, $_)}
		qw/url ca doomsday_approle_id doomsday_approle_secret/;
	if (@missing) {
		warning(
			"Not monitoring the #C{%s} %s deployment: its exodus data at #C{%s} has no %s.  ".
			"Redeploy it with a kit that stores the doomsday AppRole in exodus, then redeploy Doomsday.",
			$env_name, $type, $exodus, join(', ', map {"#C{$_}"} @missing)
		);
		return undef;
	}

	return {
		instance_groups => [{
			name => 'doomsday',
			jobs => [{
				name => 'doomsday',
				properties => {
					backends => [
						'(( append ))', {
						type => 'vault',
						name => "${env_name}-${type}",
						refresh_interval => 60,
						properties => {
							# The doomsday policy both kits write grants read on secret/*
							base_path => 'secret/',
							# Doomsday's vault client would otherwise dial port 8200
							address   => $self->_vault_address("${exodus}:url"),
							ca_certs  => _vault_op("${exodus}:ca"),
							# The server certificate names its domain, not the IP in the url
							insecure_skip_verify => $self->TRUE,
							auth => {
								role_id   => _vault_op("${exodus}:doomsday_approle_id"),
								secret_id => _vault_op("${exodus}:doomsday_approle_secret")
							}
						}}]}}]}]
	};
}
# }}}

sub _create_vault_ext_content {
	my ($self, $env_name) = @_;

	my $env_path = $env_name =~ s{-}{/}gr;
	my $vault_prefix = $self->{vault_prefixes}{$env_name} // $self->env->secrets_mount;

	return {
		instance_groups => [{
			name => 'doomsday',
			jobs => [{
				name => 'doomsday',
				properties => {
					backends => [
						'(( append ))', {
						type => 'vault',
						name => "${env_name}-vault",
						refresh_interval => 60,
						properties => {
							base_path => "${vault_prefix}/${env_path}",
							# Doomsday's vault client would otherwise dial port 8200
							address => $self->_vault_address(
								$self->env->secrets_base . 'vault:url',
								"(( vault meta.vault \"/vault:url\" ))"
							),
							ca_certs => "(( vault meta.vault \"/vault:ca\" ))",
							namespace => "(( vault meta.vault \"/vault:namespace\" ))",
							insecure_skip_verify => $self->TRUE,
							trace => $self->TRUE,
							auth => {
								role_id => "(( vault meta.vault \"/vault:approle_id\" ))",
								secret_id => "(( vault meta.vault \"/vault:approle_secret\" ))"
							}
						}}]}}]}]
	};
}

sub _create_fqdns_content {
	my ($self, $env_name) = @_;

	# The fqdns records hold one hostname per service plus metadata such as
	# env_type, so only keep values that look like hostnames.
	my %fqdns = ();
	for my $type (qw/mgmt ocf/) {
		my $fqdn_data = $self->env->vault->get($self->ocfp_vault_path($env_name,"$type/fqdns"));
		next unless $fqdn_data;
		for my $key (keys %$fqdn_data) {
			my $value = $fqdn_data->{$key};
			next if $key eq 'env_type';
			next unless defined($value) && !ref($value) && $value =~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/i;
			$fqdns{$value} = 1;
		}
	}
	my @fqdns = sort keys %fqdns;

	return undef unless @fqdns;

	# Child directors in the same bloc resolve to the same fqdns records, so
	# skip a backend that would probe an identical host list.
	my $host_set = join(',', @fqdns);
	return undef if $self->{fqdn_host_sets}{$host_set}++;

	return {
		instance_groups => [{
			name => 'doomsday',
			jobs => [{
				name => 'doomsday',
				properties => {
					backends => [
						'(( append ))', {
						type => 'tlsclient',
						name => "${env_name}-fqdns",
						properties => {
							timeout => 20,
							hosts => \@fqdns
		}}]}}]}]
	};
}
# }}}

sub _add_dynamic_config {
  my ($self, $content, $env_name, $suffix) = @_;

	return unless $content;

	my $filename = "dynamic/$env_name";
	$filename .= "-$suffix" if $suffix;
	$filename .= ".yml" unless $filename =~ /\.yml$/;

	save_to_yaml_file($content, $self->kit->path($filename));
	$self->add_files($filename);
}

# Configuration Creation and Saving Methods {{{
sub add_dynamic_credhub_config {
	my ($self, $env_name) = @_;
	$self->_add_dynamic_config(
		$self->_create_credhub_content($env_name),
		$env_name,
		'credhub'
	);
}

# add_dynamic_vault_config - monitor a BOSH-deployed Vault or OpenBAO {{{
# $type is the deployment type, vault or openbao, which names both the
# exodus data and the backend.
sub add_dynamic_vault_config {
	my ($self, $env_name, $type) = @_;
	$type //= 'vault';

	$self->_add_dynamic_config(
		$self->_create_vault_content($env_name, $type),
		$env_name,
		$type
	)
}
# }}}

sub add_dynamic_external_vault_config {
	my ($self, $env_name) = @_;

	$self->_add_dynamic_config(
		$self->_create_vault_ext_content($env_name),
		$env_name,
		'vault-external'
	);
}

sub add_dynamic_fqdns_config {
	my ($self, $env_name) = @_;

	$self->_add_dynamic_config(
		$self->_create_fqdns_content($env_name),
		$env_name,
		'fqdn'
	);
}
# }}}

1;

# vim: set ts=2 sw=2 sts=2 noet fdm=marker foldlevel=1:
