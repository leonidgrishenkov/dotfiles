function git-prune-branches --description 'Delete local branches except main/stage/prod, with their worktrees'
    # Remote branches are not touched.
    #   git-prune-branches             show the plan, ask, delete
    #   git-prune-branches --dry-run   show the plan only
    #   git-prune-branches --yes       delete without asking
    argparse n/dry-run y/yes -- $argv; or return 1

    set -l keep main stage prod

    git rev-parse --git-dir >/dev/null; or return 1

    # Every git call goes through the main checkout: a function runs in your shell, so a cd here
    # would move you, and the current directory may be a worktree that is about to go.
    set -l main_wt (git worktree list --porcelain | string replace -rf '^worktree ' '')[1]
    set -l main_branch (git -C $main_wt branch --show-current)

    # Branch -> worktree path, as two parallel lists.
    set -l wt_paths
    set -l wt_branches
    set -l wt
    for line in (git -C $main_wt worktree list --porcelain)
        switch $line
            case 'worktree *'
                set wt (string replace 'worktree ' '' -- $line)
            case 'branch refs/heads/*'
                set -a wt_paths $wt
                set -a wt_branches (string replace 'branch refs/heads/' '' -- $line)
        end
    end

    set -l doomed
    for b in (git -C $main_wt for-each-ref --format='%(refname:lstrip=2)' refs/heads/)
        if contains -- $b $keep
            continue
        else if test "$b" = "$main_branch"
            echo "skip $b: checked out in the main checkout" >&2
            continue
        end
        set -a doomed $b
    end

    if not set -q doomed[1]
        echo 'Nothing to delete.'
        return 0
    end

    echo "To delete: "(count $doomed)" branches (kept: $keep)"
    for b in $doomed
        set -l notes
        set -l i (contains -i -- $b $wt_branches)
        if test -n "$i"
            set -a notes "worktree "(string replace -- $main_wt/ '' $wt_paths[$i])
            set -l dirty (git -C $wt_paths[$i] status --porcelain 2>/dev/null)
            set -q dirty[1]; and set -a notes 'UNCOMMITTED CHANGES'
        end
        set -l unpushed (git -C $main_wt rev-list --count refs/heads/$b --not --remotes)
        if test "$unpushed" -gt 0
            set -l word commits
            test $unpushed -eq 1; and set word commit
            set -a notes "$unpushed $word on no remote"
        end
        if set -q notes[1]
            echo "  $b  ["(string join ', ' -- $notes)"]"
        else
            echo "  $b"
        end
    end

    set -q _flag_dry_run; and return 0
    if not set -q _flag_yes
        read -l -P 'Delete them all? [y/N] ' answer
        string match -qir '^y(es)?$' -- $answer; or return 1
    end

    # Drop records of worktrees whose directory is already gone, so their branches can be deleted.
    git -C $main_wt worktree prune

    set -l failed
    for b in $doomed
        set -l i (contains -i -- $b $wt_branches)
        if test -n "$i"; and test -d $wt_paths[$i]
            set -l p $wt_paths[$i]
            # Don't leave the shell in a directory that no longer exists. Case-insensitive, as
            # the macOS file system is: ~/code and ~/Code are the same directory.
            set -l here (pwd -P)
            if string match -qi -- $p $here; or string match -qi -- "$p/*" $here
                echo "cd $main_wt"
                cd $main_wt
            end
            if not git -C $main_wt worktree remove --force $p
                set -a failed $b
                continue
            end
        end
        git -C $main_wt branch -D $b; or set -a failed $b
    end

    if set -q failed[1]
        echo "Failed: $failed" >&2
        return 1
    end
end
