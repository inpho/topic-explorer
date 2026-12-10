import argparse
from subprocess import check_output, CalledProcessError
import sys


import git
from git.exc import GitCommandError

from topicexplorer import __version__

parser = argparse.ArgumentParser(description='Build and upload a topicexplorer release.')
parser.add_argument('target', nargs='?', choices=['test'], default=None,
                    help="upload to TestPyPI instead of PyPI")
parser.add_argument('--skip-tag-check', action='store_true',
                    help="skip the local/remote version tag checks and proceed anyway")
args = parser.parse_args()

### GIT CHECKS ###

# Initialize the repository
repo = git.Repo('.')

# Ensure that the branch is up to date
branch = repo.active_branch
commits_behind =list(repo.iter_commits(
    '{BRANCH}..origin/{BRANCH}'.format(BRANCH=branch.name)))
commits_ahead =list(repo.iter_commits(
    'origin/{BRANCH}..{BRANCH}'.format(BRANCH=branch.name)))

if not commits_ahead and not commits_behind:
    pass
elif commits_ahead and not commits_behind:
    print("Git branch '{}' ahead of origin. Pushing changes.\n".format(branch.name))
    repo.remotes.origin.push(branch.name)
else:
    print("Git branch '{}' out of sync. Aborting release.\n".format(branch.name))
    sys.exit(1)

current_commit = repo.head.commit.hexsha

### Check version numbers are not already online
def remote_tag_sha(name):
    """Return the commit SHA that origin's tag `name` points at, or None."""
    listing = repo.git.ls_remote('--tags', 'origin', 'refs/tags/' + name)
    sha = None
    for line in listing.splitlines():
        value, ref = line.split('\t')
        if ref == 'refs/tags/{}'.format(name):
            sha = value
        elif ref == 'refs/tags/{}^{{}}'.format(name):
            # Peeled annotated tag: prefer the commit it points at.
            sha = value
    return sha


if args.skip_tag_check:
    print("Skipping local and remote version tag checks (--skip-tag-check).\n")
else:
    if __version__ in repo.tags and current_commit != repo.tags[__version__]:
        print("Local version tag already exists: ", __version__)
        print("Increment the version number and run release again.\n")
        sys.exit(1)

    try:
        origin_sha = remote_tag_sha(__version__)
    except GitCommandError:
        print("Could not reach 'origin' to verify the version tag against GitHub.")
        print("Fix your remote, or pass --skip-tag-check to proceed anyway.\n")
        sys.exit(1)

    if origin_sha is not None and current_commit != origin_sha:
        print("GitHub version tag already exists: ", __version__)
        print("Increment the version number and run release again.\n")
        sys.exit(1)

### Build and upload to PyPI ###
try:
    if args.target == 'test':
        check_output("twine upload -r testpypi dist/*", shell=True)
    else:
        print("Building sdist and bdist_wheel")
        check_output("uv build", shell=True)

        print("Uploading wheel to PyPI.")
        check_output("twine upload dist/* -r topicexplorer", shell=True)

except CalledProcessError as e:
    print("\nFailed to upload the package to PyPI.\n")
    sys.exit(1)

print("Creating local tag for release.\n")
repo.create_tag(__version__)

print("Pushing tag to GitHub.\n")
repo.remotes.origin.push(__version__)

print("Release complete.\n")
