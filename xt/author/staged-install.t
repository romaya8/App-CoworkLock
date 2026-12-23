use strict;
use warnings;
use Capture::Tiny 'capture';
use Config;
use File::Compare 'compare';
use Path::Tiny 'path';
use Sys::Path;
use Test::More;

my $stage = Path::Tiny->tempdir;
my ($out, $err, $status) = capture {
    system($^X, 'Build', 'install', "--destdir=$stage",
        '--install_path', 'lib=/lib', '--install_path', 'script=/bin');
};
is($status, 0, 'stage the built distribution') or BAIL_OUT($out . $err);

my $skill = path('cowork-dir', 'skills', 'cowork-dir');
my $staged_docs = path("$stage" . Sys::Path->docdir);
my $staged_skill = $staged_docs->child($skill);
for my $name (qw(SKILL.md README.md)) {
    my $installed = $staged_skill->child($name);
    ok($installed->is_file, "$name installed under the Sys::Path documentation directory")
        or next;
    is(compare($installed, path('docs', $skill, $name)), 0, "$name installed verbatim");
}
ok(!$staged_skill->child('exams')->exists, 'the exams were excluded from installation');
ok(!$staged_docs->child('todo')->exists, 'local task records were excluded from installation');

my $lib = $stage->child('lib');
my $script = $stage->child('bin', 'cowork-dir');
ok(-x $script, 'cowork-dir was installed as an executable');
ok($lib->child(qw(App CoworkLock.pm))->is_file, 'the module was installed');
local $ENV{PERL5LIB} = join $Config{path_sep}, $lib, grep { length } ($ENV{PERL5LIB} // '');
local $ENV{PERL5OPT};
($out, $err, $status) = capture { system($^X, "$script", '--version') };
is($status, 0, 'the installed executable runs with the staged library') or diag($err);
like($out, qr/\d+\.\d+/, 'the installed executable reports its version');

($out, $err, $status) = capture {
    system($^X, '-MApp::CoworkLock::SPc', '-e',
        'die "loaded SPc from outside the stage\n" if $INC{"App/CoworkLock/SPc.pm"} ne shift;
         die "loaded Sys::Path\n" if $INC{"Sys/Path.pm"};
         print App::CoworkLock::SPc->docdir',
        $lib->child(qw(App CoworkLock SPc.pm))->stringify);
};
is($status, 0, 'the installed accessor loads without Sys::Path') or diag($err);
is($out, Sys::Path->docdir, 'the installed accessor returns the final documentation directory');

done_testing;
