package App::CoworkLock::SPc;

use strict;
use warnings;

use File::Spec;
use Sys::Path; # remove after install

sub _path_types { qw(prefix docdir) }

sub prefix { Sys::Path->find_distribution_root(__PACKAGE__) }
sub docdir { File::Spec->catdir(__PACKAGE__->prefix, 'docs') }

1;

__END__

=head1 NAME

App::CoworkLock::SPc - documentation path of App-CoworkLock

=head1 SYNOPSIS

    use File::Spec;
    use App::CoworkLock::SPc;

    my $skill = File::Spec->catfile(
        App::CoworkLock::SPc->docdir, qw(cowork-dir skills cowork-dir SKILL.md),
    );

=head1 METHODS

=head2 prefix

The checkout root during development and the Sys::Path prefix after install.

=head2 docdir

The parent directory of the F<cowork-dir/> documentation tree. In a checkout
this is F<docs/>. The installer replaces the accessor with the documentation
path configured by L<Sys::Path>.

=cut
