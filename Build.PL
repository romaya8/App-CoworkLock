use strict;
use warnings;
use Module::Build 0.4004;
use Module::Build::SysPath 0.20;

# The holder of a lock is looked up in /proc.
die "OS unsupported\n" if !-r '/proc/self/stat';

my $builder = Module::Build::SysPath->new(
    module_name        => 'App::CoworkLock',
    dist_author        => 'Romaya <romaya@jkelab.com>',
    dist_abstract      => 'Let one worker at a time change a folder',
    dist_version_from  => 'lib/App/CoworkLock.pm',
    license            => 'mit',
    script_files       => ['bin/cowork-dir'],
    configure_requires => {
        'Module::Build'          => '0.4004',
        'Module::Build::SysPath' => '0.20',
    },
    build_requires => {
        'Module::Build::SysPath' => '0.20',
    },
    requires => {
        'perl'           => '5.014',
        'Cwd'            => 0,
        'Errno'          => 0,
        'Fcntl'          => 0,
        'File::Basename' => 0,
        'File::Spec'     => 0,
        'Getopt::Long'   => '2.36',
        'POSIX'          => 0,
        'strict'         => 0,
        'warnings'       => 0,
    },
    test_requires => {
        'File::Copy' => 0,
        'File::Temp' => 0,
        'Test::More' => '0.96',
    },
    meta_merge => {
        'meta-spec' => {version => 2},
        resources   => {
            repository => {
                url  => 'https://github.com/romaya8/App-CoworkLock.git',
                web  => 'https://github.com/romaya8/App-CoworkLock',
                type => 'git',
            },
            bugtracker => {web => 'https://github.com/romaya8/App-CoworkLock/issues'},
        },
        prereqs => {
            develop => {
                requires => {
                    'Capture::Tiny'           => 0,
                    'Path::Tiny'              => 0,
                    'Test::CPAN::Meta'        => 0,
                    'Test::Pod'               => '1.41',
                },
            },
        },
    },
    add_to_cleanup => ['App-CoworkLock-*'],
);

$builder->create_build_script;
