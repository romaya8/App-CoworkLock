package App::CoworkLock;

use 5.014;
use strict;
use warnings;
use Cwd            qw(abs_path);
use Errno          qw(ENOENT EPERM);
use Fcntl          qw(LOCK_EX LOCK_NB O_CREAT O_EXCL O_WRONLY);
use File::Basename qw(dirname);
use Getopt::Long   qw(GetOptionsFromArray);
use POSIX          qw(strftime uname);

our $VERSION = '0.001';

my $LOCK_FILE  = '.cowork-dir.lock';
my @FIELDS     = qw(pid start boot host pidns thread worker user since count task);
my @IDENTITY   = qw(pid start boot pidns thread);
my $MAX_WAIT   = 300;
my $GUARD_WAIT = 5;
my $COMMITS    = 5;
my %IS_AGENT   = map {$_ => 1} qw(claude codex agy gemini);

sub run {
    my ($class, @args) = @_;
    my $status = eval {main(@args)};
    return $status if defined $status;
    print STDERR "cowork-dir: $@";
    return 2;
}

sub main {
    my (@args) = @_;
    my %opt = (wait => 0);
    GetOptionsFromArray(\@args, \%opt, 'pid=i', 'task=s', 'wait=i', 'force', 'git', 'version', 'help|h') or return usage();
    return help() if $opt{help};
    if ($opt{version}) { print "cowork-dir $VERSION\n"; return 0 }
    my $command  = shift @args // '';
    my %commands = (acquire => \&acquire, release => \&release, status => \&status);
    my $run      = $commands{$command};
    my $dir      = shift @args // '.';
    return usage() if !$run || @args;
    fail('acquire needs --task TEXT') if $command eq 'acquire' && ($opt{task} // '') !~ /\S/;
    fail("--wait takes 0 to $MAX_WAIT seconds") if $opt{wait} < 0 || $opt{wait} > $MAX_WAIT;
    return $run->(folder($dir, $opt{git}), whoami(\%opt), \%opt);
}

sub acquire {
    my ($dir, $me, $opt) = @_;
    $me->{pid} or fail('no agent or terminal found above this process; --pid needs one that outlives this call');
    my $deadline = time + $opt->{wait};
    my ($lock, $state);
    while (1) {
        my $guard = guard($dir);
        $lock  = read_lock($dir);
        $state = state_of($lock, $me);
        if ($state ne 'held' && $state ne 'unknown') {
            # A subagent has the PID of its main session. Counting keeps its
            # release from ending the lock of the main session.
            $me->{since} = strftime('%Y-%m-%d %H:%M:%S', localtime);
            $me->{count} = 1;
            $me = {%$lock, count => ($lock->{count} || 1) + 1} if $state eq 'yours';
            write_lock($dir, $me);
            last;
        }
        return held($dir, $lock, $state) if time >= $deadline;
        close $guard;
        sleep 1;
    }
    print "acquired: $dir\n";
    print "the previous lock was stale, its worker is gone:\n", format_lock($lock) if $state eq 'stale';
    if ($state eq 'yours') {
        print "you already held it for: $me->{task}\n";
        return 0;
    }
    my $changes = uncommitted($dir);
    print "cannot list uncommitted changes, git status failed\n" if !defined $changes;
    print "WARNING: uncommitted changes, somebody may still be working on them:\n", $changes if length $changes;
    my $commits = last_commits($dir);
    print "cannot list the last commits, git log failed\n" if !defined $commits;
    print "last commits:\n", $commits if length $commits;
    return 0;
}

sub release {
    my ($dir, $me, $opt) = @_;
    my $guard = guard($dir);
    my $lock  = read_lock($dir);
    my $state = state_of($lock, $me);
    if ($state eq 'free') { print "free: $dir\n"; return 0 }
    return held($dir, $lock, $state) if $state ne 'yours' && !$opt->{force};
    if ($state eq 'yours' && !$opt->{force} && ($lock->{count} || 1) > 1) {
        $lock->{count}--;
        write_lock($dir, $lock);
        print "released: $dir\nan earlier acquire still holds it for: $lock->{task}\n";
        return 0;
    }
    unlink "$dir/$LOCK_FILE" or fail("cannot delete $dir/$LOCK_FILE: $!");
    close $guard;
    print "released: $dir\n", $state eq 'yours' ? () : format_lock($lock);
    # An untracked file leaves no trace. One that is staged or committed does.
    if (git_root($dir) && length(git_status($dir, $LOCK_FILE) // '')) {
        my $quoted = $dir =~ s/'/'\\''/gr;
        print "the lock file is in git, take it out with\n    git -C '$quoted' rm -q --cached $LOCK_FILE\n";
    }
    return 0;
}

sub status {
    my ($dir, $me) = @_;
    my $lock  = read_lock($dir);
    my $state = state_of($lock, $me);
    return held($dir, $lock, $state) if $state eq 'held' || $state eq 'unknown';
    print "$state: $dir\n", $lock ? format_lock($lock) : ();
    return 0;
}

# free, yours, stale, held, or unknown when the holder cannot be checked.
sub state_of {
    my ($lock, $me) = @_;
    return 'free'    if !$lock;
    return 'unknown' if grep {!length($lock->{$_} // '')} qw(pid start boot host pidns);
    return 'yours'   if $me->{pid} && !grep {($lock->{$_} // '') ne ($me->{$_} // '')} @IDENTITY;
    # Another boot is a restart of this host, or another host that shares the folder.
    return $lock->{host} eq $me->{host} ? 'stale' : 'unknown' if $lock->{boot} ne $me->{boot};
    # Processes of another PID namespace are invisible here, not gone.
    return 'unknown' if $lock->{pidns} ne $me->{pidns};
    # With hidepid, /proc does not show the processes of other users.
    return 'unknown' if !-r "/proc/$lock->{pid}/stat" && (kill(0, $lock->{pid}) || $! == EPERM);
    my $process = process($lock->{pid});
    return $process && $process->{start} == $lock->{start} ? 'held' : 'stale';
}

sub whoami {
    my ($opt) = @_;
    my $pid     = $opt->{pid} // agent_pid() // terminal_pid();
    my $process = $pid && process($pid);
    fail("no process with PID $pid") if $pid && !$process;
    return {
        pid    => $pid,
        start  => $process && $process->{start},
        boot   => boot_id(),
        host   => (uname())[1],
        pidns  => readlink('/proc/self/ns/pid') // fail("cannot read the PID namespace: $!"),
        thread => $ENV{CODEX_THREAD_ID},
        worker => $process && $process->{name},
        user   => scalar getpwuid($<),
        task   => $opt->{task},
    };
}

# The shell of a tool call ends with the call; the agent above it stays.
sub agent_pid {
    my $pid = getppid();
    while ($pid > 1) {
        my $process = process($pid) or return;
        return $pid if $IS_AGENT{$process->{name}};
        $pid = $process->{parent};
    }
    return;
}

# For a person at a terminal: the shell that the terminal started.
sub terminal_pid {
    my $me = process($$);
    return if !$me || !$me->{tty} || !process($me->{session});
    return $me->{session};
}

# Nothing for a process that is gone or a zombie.
sub process {
    my ($pid) = @_;
    open(my $fh, '<', "/proc/$pid/stat") or return;
    my $stat = <$fh> // return;
    # The name may contain spaces and parentheses.
    my ($name, $rest) = $stat =~ /^\d+ \((.*)\) (.*)$/s or return;
    my @field = split ' ', $rest;
    return if $field[0] =~ /^[ZX]$/;
    return {name => $name, parent => $field[1], session => $field[3], tty => $field[4], start => $field[19]};
}

sub boot_id {
    my $file = '/proc/sys/kernel/random/boot_id';
    open(my $fh, '<', $file) or fail("cannot read $file: $!");
    chomp(my $id = <$fh>);
    return $id;
}

sub held {
    my ($dir, $lock, $state) = @_;
    my %text = (
        held    => 'held by another worker',
        unknown => 'held, the holder cannot be checked',
        stale   => 'stale, acquire takes it over',
    );
    print "$text{$state}: $dir\n", format_lock($lock);
    return 1;
}

# Reading the lock and changing it must be one step. The flock ends with the
# returned handle, and with the process if that dies.
sub guard {
    my ($dir) = @_;
    open(my $fh, '<', $dir) or fail("cannot open $dir: $!");
    my $deadline = time + $GUARD_WAIT;
    until (flock($fh, LOCK_EX | LOCK_NB)) {
        fail("$dir is busy: another process keeps it locked with flock") if time > $deadline;
        select undef, undef, undef, 0.05;
    }
    return $fh;
}

sub read_lock {
    my ($dir) = @_;
    open(my $fh, '<', "$dir/$LOCK_FILE") or do {
        return if $! == ENOENT;
        return {};    # exists, so it is held
    };
    my %lock = map {/^(\w+): (.*)$/ ? ($1 => $2) : ()} <$fh>;
    return \%lock;
}

# Replacing the file also works when another user owns the old one.
sub write_lock {
    my ($dir, $lock) = @_;
    my $file = "$dir/$LOCK_FILE";
    my $new  = "$file.new";
    unlink $new;
    # Never follow a link that somebody else put here.
    sysopen(my $fh, $new, O_CREAT | O_EXCL | O_WRONLY) or fail("cannot write $new: $!");
    print {$fh} format_lock($lock);
    close $fh or fail("cannot write $new: $!");
    chmod 0644, $new or fail("cannot chmod $new: $!");
    rename $new, $file or fail("cannot replace $file: $!");
    return;
}

sub format_lock {
    my ($lock) = @_;
    return join '', map {"$_: " . ($lock->{$_} // '') =~ s/\s+/ /gra . "\n"} @FIELDS;
}

# Empty outside a Git working tree, undef when git fails.
sub uncommitted {
    my ($dir) = @_;
    return '' if !git_root($dir);
    return git_status($dir, '.', ":(exclude)$LOCK_FILE");
}

# Empty outside a Git working tree and before the first commit, undef when git
# fails.
sub last_commits {
    my ($dir) = @_;
    my $root = git_root($dir) // return '';
    return '' if !defined git($dir, qw(rev-parse --quiet --verify HEAD));
    # A path hides merges, so name one only for a subfolder.
    return git($dir, 'log', "-$COMMITS", '--no-show-signature', '--format=%h %cr, %an: %s', $dir eq $root ? () : ('--', '.'));
}

sub git_status {
    my ($dir, @paths) = @_;
    return git($dir, 'status', '--short', '--', @paths);
}

# The output of a git command, undef when it fails.
sub git {
    my ($dir, @args) = @_;
    # Git sets these in hooks. They would override the directory.
    delete local @ENV{qw(GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE)};
    no warnings 'exec';
    open(my $fh, '-|', 'git', '-C', $dir, @args) or return;
    my $output = join '', <$fh>;
    return close $fh ? $output : undef;
}

# The nearest folder with .git in it: a folder, or a file in linked worktrees
# and submodules.
sub git_root {
    my ($dir) = @_;
    while (!-e "$dir/.git") {
        return if $dir eq '/';
        $dir = dirname($dir);
    }
    return $dir;
}

sub folder {
    my ($dir, $git) = @_;
    my $path = length $dir ? abs_path($dir) : undef;
    fail("no folder '$dir'") if !defined $path || !-d $path;
    return $git && git_root($path) || $path;
}

sub fail {
    my ($message) = @_;
    die "$message\n";
}

sub help {
    print <<"END_HELP";
usage: cowork-dir acquire [--git] [DIR] --task TEXT [--wait SECONDS]
       cowork-dir release [--git] [DIR] [--force]
       cowork-dir status  [--git] [DIR]

Let one worker at a time change a folder, by default the current one.

  acquire         take the lock
  release         give the lock back
  status          show whether the folder is locked, and by whom

  --git           lock the root of the Git repository that contains DIR
  --task TEXT     what you are going to do, shown to others
  --wait SECONDS  keep trying to acquire, at most $MAX_WAIT seconds
  --force         release the lock of another worker
  --pid PID       process that holds the lock, by default your agent or shell
  --version       print the version
  -h, --help      print this help

Exit status: 0 done, 1 held by another worker, 2 error.
See perldoc cowork-dir for the manual.
END_HELP
    return 0;
}

sub usage {
    print STDERR "usage: cowork-dir acquire|release|status [--git] [DIR], see perldoc cowork-dir\n";
    return 2;
}

1;

__END__

=encoding utf-8

=head1 NAME

App::CoworkLock - let one worker at a time change a folder

=head1 SYNOPSIS

    use App::CoworkLock;

    exit App::CoworkLock->run(@ARGV);

=head1 DESCRIPTION

This module implements the L<cowork-dir> command. Its manual describes the
commands, the exit status and the lock file.

=head1 METHODS

=head2 run

Runs one command with the given arguments and returns its exit status. It
prints to standard output, and errors to standard error. L<cowork-dir/--pid PID>
describes who becomes the holder of a lock.

=head1 SEE ALSO

=over

=item L<agent-lock|https://github.com/kigster/agent-lock>

Ruby. Locks files, folders and path patterns for coding agents, also across
machines through Redis. Its locks expire.

=item L<Agentlocks|https://github.com/simke9445/agentlocks>

Node. Leases for single files, so that several agents can share one Git working
tree.

=item L<flock(1)>

Holds a lock as long as a command runs.

=item L<dotlockfile(1)>

Lock files for shell scripts and mailboxes.

=item L<git-worktree(1)>

A separate checkout for each worker, the better choice for parallel work in one
repository.

=back

C<cowork-dir> locks a whole folder with one file that you can see and read. The
lock stays between commands, as long as the worker's process lives.

=head1 AUTHOR

Romaya <romaya@jkelab.com>

=head1 CONTRIBUTORS

    Jozef Kutej

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Romaya, licensed under the MIT (X11)
License.

=cut
