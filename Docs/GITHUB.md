# Publishing to your private GitHub repository

The intended remote is https://github.com/sachinharle/MacLabVM.

A Git bundle preserves the baseline branch, version tag, and development branch.
Clone the bundle into a fresh directory rather than overwriting your working
project. The bundle contains source code and Git history only.

```bash
cd ~/Developments
git clone -b main ~/Downloads/MacLabVM-v0.2.0-dev.1.bundle MacLabVM-git
cd MacLabVM-git
git branch development/v0.2.0 origin/development/v0.2.0
git remote set-url origin https://github.com/sachinharle/MacLabVM.git
git remote -v
```

If the private repository is already created and empty, authenticate using
GitHub CLI on your Mac (install `gh` through Homebrew if needed), and push:

```bash
gh auth login
gh auth setup-git
git push -u origin main
git push -u origin development/v0.2.0
git push origin v0.1.1
git switch development/v0.2.0
```

If the repository already contains commits, do not force-push. Inspect the
remote history and merge intentionally. Do not paste tokens or passwords into a
chat or terminal script.

If the repository doesn't exist, remove the local origin and create a new private
one via `gh repo create MacLabVM --private --source=. --remote=origin --push`
after authenticating, then push the branch and tag above.

VMs are stored under Application Support, outside the Git repository. Never add
VM disks, installation media, guest OS data, logs, or credentials to Git.
