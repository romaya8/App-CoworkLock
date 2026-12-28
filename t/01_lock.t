use strict;
use warnings;
use Cwd            qw(abs_path getcwd);
use Fcntl          qw(LOCK_EX LOCK_NB);
use File::Basename qw(basename dirname);
use File::Copy     qw(copy);
use File::Temp     qw(tempdir);
use POSIX ();
use Test::More;

# Runs bin/cowork-dir on temporary folders. Lock holders are real child
# processes, passed with --pid.

my $dist   = abs_path(dirname(__FILE__) . '/..');
my $script = "$dist/bin/cowork-dir";
my $lock   = '.cowork-dir.lock';
my $test_pid = $$;
my @children;

delete $ENV{CODEX_THREAD_ID};
$ENV{LC_ALL} = 'C';    # git translates the age of commits
umask 0077;

subtest 'one holder' => sub {
    my $repo = new_repo();
    my $pid  = holder();

    is_run([$repo, 'status', '--pid', $pid], 0, qr/^free: \Q$repo\E$/m, 'free at first');
    is_run([$repo, 'acquire', '--pid', $pid, '--task', 'first task'], 0, qr/^acquired/m, 'acquire');
    ok(-e "$repo/$lock", 'lock file in the folder');
    is_run([$repo, 'status', '--pid', $pid], 0, qr/^yours.*^task: first task\n/ms, 'status shows own lock');
    is_run([$repo, 'release', '--pid', $pid], 0, qr/^released/m, 'release');
    ok(!-e "$repo/$lock", 'lock file is gone');
    is_run([$repo, 'release', '--pid', $pid], 0, qr/^free: \Q$repo\E$/m, 'releasing a free lock is no error');
};

# Subagents run in the process of the main session, so both are one holder.
subtest 'the last release of a holder ends the lock' => sub {
    my $repo = new_repo();
    my @pid  = ('--pid', holder());
    run($repo, 'acquire', @pid, '--task', 'main task');
    is_run([$repo, 'acquire', @pid, '--task', 'part of it'], 0, qr/^acquired.*^you already held it for: main task$/ms, 'acquire again');
    is_run([$repo, 'release', @pid], 0, qr/^released.*^an earlier acquire still holds it for: main task$/ms, 'first release');
    is_run([$repo, 'status', @pid], 0, qr/^yours.*^task: main task$/ms, 'the lock and its task are still there');
    is_run([$repo, 'release', @pid], 0, qr/\Areleased: \Q$repo\E\n\z/, 'last release');
    is_run([$repo, 'status', @pid], 0, qr/^free/, 'the folder is free');

    run($repo, 'acquire', @pid, '--task', 'x') for 1 .. 2;
    is_run([$repo, 'release', '--force', @pid], 0, qr/^released/, '--force');
    ok(!-e "$repo/$lock", 'removes it at once');
};

subtest 'second holder is refused' => sub {
    my $repo = new_repo();
    my ($first, $second) = (holder(), holder());
    run($repo, 'acquire', '--pid', $first, '--task', "line one\nvoil\xc3\xa0 two");

    my $held = qr/^held.*^pid: $first\n.*^user: \S+\n.*^since: \d{4}-\d\d-\d\d .*^task: line one voil\xc3\xa0 two\n/ms;
    is_run([$repo, 'acquire', '--pid', $second, '--task', 'other'], 1, $held, 'acquire names the holder');
    is_run([$repo, 'status',  '--pid', $second], 1, $held, 'status names the holder');
    is_run([$repo, 'release', '--pid', $second], 1, $held, 'release of a foreign lock is refused');
    is_run([$repo, 'status',  '--pid', $first], 0, qr/^yours/m, 'the first holder keeps the lock');
};

subtest 'the holder is the agent process above the shell' => sub {
    my $repo  = new_repo();
    my $agent = tempdir(CLEANUP => 1) . '/claude';
    copy('/bin/bash', $agent) && chmod(0755, $agent) or die "cannot copy bash: $!";

    # Two calls from separate shells below one agent process. The trailing
    # "true" keeps bash from replacing itself with its last command.
    spew("$agent.sh", <<"END_SH");
echo "agent pid \$\$"
bash -c '"$^X" "-I$dist/lib" "$script" acquire --task agent "$repo"; true'
bash -c '"$^X" "-I$dist/lib" "$script" status "$repo"; true'
true
END_SH
    my $output = qx{"$agent" "$agent.sh" 2>&1};
    my ($pid) = $output =~ /^agent pid (\d+)$/m;
    like($output, qr/^yours: \Q$repo\E\n.*^pid: $pid\n.*^worker: claude\n/ms, 'second call recognizes its own lock');

    my ($exit, $error) = run_detached(qq{"$^X" "-I$dist/lib" "$script" acquire --task x "$repo"});
    is($exit, 2, 'neither an agent nor a terminal is an error');
    like($error, qr/no agent or terminal/, 'and says so');

    is_run([$repo, 'acquire', '--pid', 2**22 + 1, '--task', 'x'], 2, qr/no process/, '--pid without a process is an error');
};

subtest 'without an agent the holder is the shell of the terminal' => sub {
    plan skip_all => 'needs script(1) of util-linux' if system('script --version >/dev/null 2>&1');
    my $repo = new_repo();
    my $dir  = tempdir(CLEANUP => 1);
    my $run  = qq{"$^X" "-I$dist/lib" "$script"};
    spew("$dir/terminal.sh", <<"END_SH");
echo "shell pid \$\$"
$run acquire --task human "$repo"
(bash -c '$run status "$repo"; true')
$run release "$repo"
true
END_SH
    my (undef, $output) = run_detached(qq{script -qec "bash $dir/terminal.sh" /dev/null });
    $output =~ s/\r//g;
    my ($pid) = $output =~ /^shell pid (\d+)$/m;
    like($output, qr/^acquired.*^yours: \Q$repo\E\n.*^pid: $pid\n.*^task: human\n.*^released/ms, 'acquire, status and release agree');
};

subtest 'Codex threads in one process are different holders' => sub {
    my $repo = new_repo();
    my $pid  = holder();
    local $ENV{CODEX_THREAD_ID} = 'thread-1';
    run($repo, 'acquire', '--pid', $pid, '--task', 'x');
    is_run([$repo, 'status', '--pid', $pid], 0, qr/^yours/m, 'same thread');
    $ENV{CODEX_THREAD_ID} = 'thread-2';
    is_run([$repo, 'acquire', '--pid', $pid, '--task', 'y'], 1, qr/^held.*^thread: thread-1$/ms, 'other thread');
};

subtest 'stale locks are taken over' => sub {
    my $me = holder();
    my %break = (
        'process gone'       => sub {my ($pid) = @_; kill 'KILL', $pid; waitpid $pid, 0},
        'zombie process'     => sub {my ($pid) = @_; kill 'KILL', $pid; wait_for(sub {slurp("/proc/$pid/stat") =~ /\) Z /})},
        'PID used again'     => sub {edit_lock($_[1], start => 1)},
        'host was restarted' => sub {edit_lock($_[1], boot => 'other-boot')},
    );
    for my $case (sort keys %break) {
        my $repo = new_repo();
        my $old  = holder();
        run($repo, 'acquire', '--pid', $old, '--task', 'crashed task');
        spew("$repo/half-done.txt", "x\n");
        $break{$case}->($old, $repo);
        if ($case eq 'process gone') {
            is_run([$repo, 'status', '--pid', $me], 0, qr/^stale.*^task: crashed task$/ms, "$case: status");
            is_run([$repo, 'release', '--pid', $me], 1, qr/^stale.*^task: crashed task$/ms, "$case: not mine to release");
        }
        is_run([$repo, 'acquire', '--pid', $me, '--task', 'new task'], 0,
            qr/^acquired.*stale.*^task: crashed task\n.*^\?\? half-done\.txt$/ms, "$case: takeover shows old holder and changes");
    }
};

subtest 'a lock that cannot be checked counts as held' => sub {
    my $me = holder();
    my %break = (
        'other PID namespace' => sub {edit_lock($_[0], pidns => 'pid:[1]'); edit_lock($_[0], start => 1)},
        'other host'          => sub {edit_lock($_[0], host => 'other-host'); edit_lock($_[0], boot => 'other-boot')},
        'garbage content'     => sub {spew("$_[0]/$lock", "garbage\n")},
        # Root may read everything.
        $> ? ('no read permission' => sub {chmod 0, "$_[0]/$lock" or die "chmod: $!"}) : (),
    );
    for my $case (sort keys %break) {
        my $repo = new_repo();
        run($repo, 'acquire', '--pid', holder(), '--task', 'x');
        $break{$case}->($repo);
        is_run([$repo, $_, '--pid', $me, '--task', 'y'], 1, qr/^held.*cannot be checked/ms, "$case: $_")
            for 'acquire', $case eq 'garbage content' ? qw(status release) : ();
    }
};

subtest 'simultaneous acquire has one winner' => sub {
    my @agents = map {holder()} 1 .. 10;
    my @winners;
    for my $round (1 .. 3) {
        my $repo = new_repo();
        run($repo, 'acquire', '--pid', $agents[0], '--task', 'x');
        edit_lock($repo, start => 1);
        # Holding the guard lets all of them queue up before the first one acts.
        open(my $guard, '<', $repo) or die "open: $!";
        flock($guard, LOCK_EX) or die "flock: $!";
        my @started = map {start($repo, 'acquire', '--pid', $_, '--task', 'x')} @agents;
        select undef, undef, undef, 0.7;
        close $guard;
        push @winners, scalar grep {(finish($_))[0] == 0} @started;
    }
    is("@winners", '1 1 1', 'also when all of them find a stale lock');
};

subtest '--wait' => sub {
    my $repo = new_repo();
    my ($first, $second) = (holder(), holder());
    run($repo, 'acquire', '--pid', $first, '--task', 'x');

    my $begin = time;
    is_run([$repo, 'acquire', '--pid', $second, '--task', 'y', '--wait', 1], 1, qr/^held.*^pid: $first$/ms, 'gives up after the limit');
    cmp_ok(time - $begin, '>=', 1, 'but not before');

    my $waiting = start($repo, 'acquire', '--pid', $second, '--task', 'y', '--wait', 30);
    run($repo, 'release', '--pid', $first);
    is((finish($waiting))[0], 0, 'succeeds when the holder releases in time');
    is((stat "$repo/$lock")[2] & 0444, 0444, 'other users can read the lock');
};

subtest 'agents that want each other\'s lock do not block forever' => sub {
    my ($repo_a, $repo_b)   = (new_repo(), new_repo());
    my ($agent_a, $agent_b) = (holder(), holder());
    run($repo_a, 'acquire', '--pid', $agent_a, '--task', 'main a');
    run($repo_b, 'acquire', '--pid', $agent_b, '--task', 'main b');

    my @waiting = (
        start($repo_b, 'acquire', '--pid', $agent_a, '--task', 'step', '--wait', 1),
        start($repo_a, 'acquire', '--pid', $agent_b, '--task', 'step', '--wait', 1),
    );
    is_deeply([map {(finish($_))[0]} @waiting], [1, 1], 'both give up');
    is_run([$repo_a, 'status', '--pid', $agent_a], 0, qr/^yours/m, 'and keep their own lock');

    run($repo_a, 'release', '--pid', $agent_a);
    is_run([$repo_a, 'acquire', '--pid', $agent_b, '--task', 'step'], 0, qr/^acquired/m, 'a released main lock lets the other through');
    is_run([$repo_b, 'status',  '--pid', $agent_b], 0, qr/^yours/m, 'which now holds both');
};

subtest 'release --force' => sub {
    my $repo = new_repo();
    run($repo, 'acquire', '--pid', holder(), '--task', 'forgotten');
    is_run([$repo, 'release', '--force', '--pid', holder()], 0, qr/^released.*^task: forgotten$/ms, 'removes a foreign lock and shows it');
    spew("$repo/$lock", "garbage\n");
    is_run([$repo, 'release', '--force', '--pid', holder()], 0, qr/^released/m, 'removes an unreadable lock');
};

subtest 'a linked worktree has its own lock' => sub {
    my $repo = new_repo();
    my $tree = tempdir(CLEANUP => 1) . '/tree';
    system(qq{cd "$repo" && git -c user.name=t -c user.email=t\@example.org commit -q --allow-empty -m x && git worktree add -q "$tree" 2>/dev/null}) == 0
        or die 'git worktree failed';
    run($repo, 'acquire', '--pid', holder(), '--task', 'main tree');
    mkdir "$tree/sub" or die "mkdir: $!";
    is_run(["$tree/sub", 'acquire', '--git', '--pid', holder(), '--task', 'worktree'], 0, qr/^acquired: \Q$tree\E$/m, 'free although the main tree is locked');
};

subtest 'uncommitted changes are shown to a new holder' => sub {
    my $repo = new_repo();
    my @pid  = ('--pid', holder());
    is_run([$repo, 'acquire', @pid, '--task', 'x'], 0, qr/\Aacquired: \Q$repo\E\n\z/, 'clean tree');
    run($repo, 'release', @pid);
    spew("$repo/left-over.txt", "x\n");
    is_run([$repo, 'acquire', @pid, '--task', 'x'], 0, qr/\Aacquired: \Q$repo\E\nWARNING: uncommitted changes, somebody may still be working on them:\n\?\? left-over\.txt\n\z/, 'warns about changes left by someone else');
    is_run([$repo, 'acquire', @pid, '--task', 'y'], 0, qr/\Aacquired: \Q$repo\E\nyou already held it for: x\n\z/, 'not repeated for the holder');
    run($repo, 'release', '--force', @pid);
    git($repo, 'add', 'left-over.txt');
    git($repo, 'commit', '-q', '-m', 'x');
    local $ENV{GIT_DIR} = new_repo() . '/.git';
    is_run([$repo, 'acquire', @pid, '--task', 'x'], 0, qr/^acquired: \Q$repo\E\n(?!.*WARNING).*^last commits:\n\w+ .*: x$/ms, 'GIT_DIR of another repository is ignored');
};

subtest 'the last commits are shown to a new holder' => sub {
    my $repo = new_repo();
    my @pid  = ('--pid', holder());
    mkdir "$repo/$_" or die "mkdir: $!" for qw(lib docs);
    for my $n (1 .. 6) {
        my $file = $n == 2 ? 'docs/a.txt' : 'lib/a.txt';
        spew("$repo/$file", "$n\n");
        git($repo, 'add', $file);
        git($repo, 'commit', '-q', '-m', "change $n");
    }
    my $line = sub {qr/[0-9a-f]{7,} \d+ seconds? ago, t: change $_[0]\n/};
    my $five = join '', map {$line->($_)} reverse 2 .. 6;
    is_run([$repo, 'acquire', @pid, '--task', 'x'], 0, qr/\Aacquired: \Q$repo\E\nlast commits:\n$five\z/, 'five, the newest first');
    is_run([$repo, 'acquire', @pid, '--task', 'y'], 0, qr/\Aacquired: \Q$repo\E\nyou already held it for: x\n\z/, 'not repeated for the holder');

    my $docs = $line->(2);
    is_run(["$repo/docs", 'acquire', @pid, '--task', 'x'], 0, qr/^last commits:\n$docs\z/m, 'a subfolder shows only its own');
};

subtest 'a folder without git' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my @pid = ('--pid', holder());
    spew("$dir/note.txt", "x\n");
    is_run([$dir, 'acquire', @pid, '--task', 'x'], 0, qr/\Aacquired: \Q$dir\E\n\z/, 'acquire, no list of changes and no error');
    run($dir, 'release', @pid);

    my $cwd = getcwd();
    chdir $dir or die "chdir: $!";
    my ($exit, $output) = finish(start(undef, 'acquire', @pid, '--task', 'x'));
    chdir $cwd or die "chdir: $!";
    is($output, "acquired: $dir\n", 'the current folder is the default');
    ok(-e "$dir/$lock", 'and holds the lock file');
};

subtest 'the lock is visible in git' => sub {
    my $repo = new_repo() . "/it's here";
    system('git', 'init', '-q', $repo) == 0 or die 'git init failed';
    my @pid  = ('--pid', holder());
    run($repo, 'acquire', @pid, '--task', 'x');
    is(qx{git -C "$repo" status --short}, "?? $lock\n", 'as an untracked file');
    is_run([$repo, 'release', @pid], 0, qr/\Areleased: \Q$repo\E\n\z/, 'release says nothing about git');

    for my $case (qw(staged committed)) {
        run($repo, 'acquire', @pid, '--task', 'x');
        git($repo, 'add', '-A');
        git($repo, 'commit', '-q', '-m', 'x') if $case eq 'committed';
        my (undef, $output) = run($repo, 'release', @pid);
        like($output, qr/^released.*^the lock file is in git/ms, "release warns about a $case lock file");
        my ($command) = $output =~ /^    (git .*)$/m;
        system($command) if $command;
        git($repo, 'commit', '-q', '-m', 'y') if $case eq 'committed';
        is(qx{git -C "$repo" status --short}, '', "and its command cleans up the $case one");
    }
};

subtest '--git locks the nearest folder with .git' => sub {
    my $repo  = new_repo();
    my $plain = tempdir(CLEANUP => 1);
    my ($first, $second) = (holder(), holder());
    mkdir $_ or die "mkdir $_: $!" for map {"$repo/$_"} qw(lib t nested nested/sub);
    system('git', 'init', '-q', "$repo/nested") == 0 or die 'git init failed';
    mkdir "$plain/sub" or die "mkdir: $!";
    symlink "$repo/lib", "$plain/link" or die "symlink: $!";

    is_run(["$repo/lib", 'acquire', '--git', '--pid', $first, '--task', 'x'], 0, qr/^acquired: \Q$repo\E$/m, 'from a subfolder');
    ok(-e "$repo/$lock" && !-e "$repo/lib/$lock", 'the lock file is in the repository root');
    is_run(["$repo/$_", 'acquire', '--git', '--pid', $second, '--task', 'y'], 1, qr/^held.*: \Q$repo\E$/m, "a second agent is refused in $_") for 't', '../' . basename($repo);
    is_run(["$plain/link", 'status', '--git', '--pid', $first], 0, qr/^yours: \Q$repo\E$/m, 'through a symlink');
    is_run(["$repo/nested/sub", 'acquire', '--git', '--pid', $second, '--task', 'y'], 0, qr/^acquired: \Q$repo\E\/nested$/m, 'a nested repository has its own lock');
    is_run(["$plain/sub", 'acquire', '--git', '--pid', $first, '--task', 'x'], 0, qr/^acquired: \Q$plain\E\/sub$/m, 'without .git the named folder');
    is_run(["$repo/t", 'acquire', '--pid', $second, '--task', 'y'], 0, qr/^acquired: \Q$repo\E\/t$/m, 'without --git the named folder');
    is_run(["$repo/lib", 'release', '--git', '--pid', $first], 0, qr/^released: \Q$repo\E$/m, 'release from the subfolder');
};

subtest 'a stuck process cannot block a call forever' => sub {
    my $repo = new_repo();
    open(my $fh, '<', $repo) or die "open: $!";
    flock($fh, LOCK_EX) or die "flock: $!";
    local $SIG{ALRM} = sub {die "still waiting\n"};
    alarm 20;
    my @started = (start($repo, 'acquire', '--pid', holder(), '--task', 'x'), start($repo, 'release', '--force', '--pid', holder()));
    for my $command (qw(acquire release)) {
        my ($exit, $output) = finish(shift @started);
        ok($exit == 2 && $output =~ /busy/, "$command gives up") or diag("exit $exit\n$output");
    }
    alarm 0;
};

subtest 'git that is slow or fails' => sub {
    my $repo = new_repo();
    my @pid  = ('--pid', holder());
    my $bin  = tempdir(CLEANUP => 1);
    local $ENV{PATH} = "$bin:$ENV{PATH}";

    spew("$bin/git", "#!/bin/sh\necho broken >&2\nexit 128\n");
    chmod 0755, "$bin/git" or die "chmod: $!";
    is_run([$repo, 'acquire', @pid, '--task', 'x'], 0, qr/^acquired.*^cannot list uncommitted changes/ms, 'a failure is not shown as a clean tree');

    spew("$bin/git", "#!/bin/sh\ntouch '$bin/started'\nsleep 2\n");
    my $release = start($repo, 'release', @pid);
    wait_for(sub {-e "$bin/started"});
    open(my $fh, '<', $repo) or die "open: $!";
    ok(flock($fh, LOCK_EX | LOCK_NB), 'release does not block others while git runs');
    finish($release);
};

subtest 'help on request' => sub {
    my $help = qr/\Ausage: cowork-dir .*^  acquire .*^  release .*^  status .*--task.*--wait.*--pid.*perldoc cowork-dir/ms;
    for my $args ('--help', '-h', 'acquire --help') {
        my $output = qx{"$^X" "-I$dist/lib" "$script" $args 2>/dev/null};
        is($?, 0, "$args is no error");
        like($output, $help, 'and prints the help to standard output');
    }
};

subtest 'usage errors' => sub {
    my $repo = new_repo();
    my @pid  = ('--pid', holder());
    is_run([$repo, 'acquire', @pid], 2, qr/--task/, 'acquire without a task');
    is_run([$repo, 'acquire', @pid, '--task', 'x', '--wait', 301], 2, qr/300/, 'too long a wait');
    is_run([$repo, 'acquire', @pid, '--task', 'x', '--wait'], 2, qr/wait/, 'wait without a limit');
    is_run([$repo, 'steal', @pid], 2, qr/^usage/m, 'unknown command');
    is_run(["$repo/missing", 'status', @pid], 2, qr/no folder/, 'missing folder');
    is_run(['', 'status', @pid], 2, qr/no folder/, 'empty folder name');
    SKIP: {
        skip 'root may write everywhere', 1 if !$>;
        my $dir = tempdir(CLEANUP => 1);
        chmod 0500, $dir or die "chmod: $!";
        is_run([$dir, 'acquire', @pid, '--task', 'x'], 2, qr/cannot write/, 'folder without write permission');
    }
    ok(!-e "$repo/$lock", 'none of them leaves a lock');
};

done_testing();

sub new_repo {
    my $dir = tempdir(CLEANUP => 1);
    system('git', 'init', '-q', $dir) == 0 or die 'git init failed';
    return $dir;
}

sub git {
    my ($dir, @args) = @_;
    system('git', '-C', $dir, '-c', 'user.name=t', '-c', 'user.email=t@example.org', @args) == 0 or die "git @args failed";
    return;
}

# A process that lives until the test ends or kills it.
sub holder {
    my $pid = fork() // die "fork: $!";
    if (!$pid) { exec 'sleep', '600' or die "exec: $!" }
    push @children, $pid;
    return $pid;
}

# Runs a shell command without an agent or terminal above it, even if this test
# has one.
sub run_detached {
    my ($command) = @_;
    my $dir   = tempdir(CLEANUP => 1);
    my $child = fork() // die "fork: $!";
    if (!$child) {
        my $parent = $$;
        my $orphan = fork() // POSIX::_exit(1);
        POSIX::_exit(0) if $orphan;
        select undef, undef, undef, 0.01 while getppid() == $parent;
        POSIX::setsid();
        exec 'sh', '-c', qq{$command >"$dir/out" 2>&1 </dev/null; echo \$? >"$dir/tmp"; mv "$dir/tmp" "$dir/exit"};
    }
    waitpid $child, 0;
    wait_for(sub {-e "$dir/exit"});
    return (slurp("$dir/exit") + 0, slurp("$dir/out"));
}

sub run {return finish(start(@_))}

sub start {
    my ($dir, @args) = @_;
    push @args, $dir if defined $dir;
    my $pid = open(my $fh, '-|') // die "fork: $!";
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT) or die "dup: $!";
        exec $^X, "-I$dist/lib", $script, @args or die "exec: $!";
    }
    return $fh;
}

sub finish {
    my ($fh) = @_;
    my $output = do {local $/; <$fh>} // '';
    close $fh;
    return ($? >> 8, $output);
}

sub is_run {
    my ($args, $exit, $pattern, $name) = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ($got_exit, $output) = run(@$args);
    ok($got_exit == $exit && $output =~ $pattern, $name)
        or diag("exit $got_exit, expected $exit\n$output");
}

sub slurp {
    my ($file) = @_;
    open(my $fh, '<', $file) or die "$file: $!";
    local $/;
    return <$fh> // '';
}

sub spew {
    my ($file, $content) = @_;
    open(my $fh, '>', $file) or die "$file: $!";
    print {$fh} $content;
    close $fh or die "$file: $!";
    return;
}

sub edit_lock {
    my ($repo, $key, $value) = @_;
    my $content = slurp("$repo/$lock");
    $content =~ s/^$key: .*$/$key: $value/m or die "no $key in the lock file";
    spew("$repo/$lock", $content);
    return;
}

sub wait_for {
    my ($condition) = @_;
    for (1 .. 200) {
        return if $condition->();
        select undef, undef, undef, 0.05;
    }
    die 'timeout';
}

END {
    if ($$ == $test_pid) {
        my $status = $?;
        kill 'KILL', @children;
        waitpid $_, 0 for @children;
        $? = $status;
    }
}
