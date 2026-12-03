# skip_global_compinit=1
ANTIGEN_AUTO_UPDATE=false

# Parent shells can export the root of a different Spaceship installation.
# Let this theme locate its own files; keep its readonly root when reloading.
if [[ "${(t)SPACESHIP_ROOT}" != *readonly* ]]; then
  unset SPACESHIP_ROOT
fi

# Add bin files in dotfiles in path
export PATH="$HOME/.dotfiles/bin:$PATH"


# Uncomment the following line to use case-sensitive completion.
# CASE_SENSITIVE="true"

# Uncomment the following line to use hyphen-insensitive completion. Case
# sensitive completion must be off. _ and - will be interchangeable.
# HYPHEN_INSENSITIVE="true"

# Uncomment the following line to disable bi-weekly auto-update checks.
# DISABLE_AUTO_UPDATE="true"

# Uncomment the following line to change how often to auto-update (in days).
# export UPDATE_ZSH_DAYS=13

# Uncomment the following line to disable colors in ls.
# DISABLE_LS_COLORS="true"

# Uncomment the following line to disable auto-setting terminal title.
# DISABLE_AUTO_TITLE="true"

# Uncomment the following line to enable command auto-correction.
# ENABLE_CORRECTION="true"

# Uncomment the following line to display red dots whilst waiting for completion.
# COMPLETION_WAITING_DOTS="true"

# Uncomment the following line if you want to disable marking untracked files
# under VCS as dirty. This makes repository status check for large repositories
# much, much faster.
# DISABLE_UNTRACKED_FILES_DIRTY="true"

# Uncomment the following line if you want to change the command execution time
# stamp shown in the history command output.
# The optional three formats: "mm/dd/yyyy"|"dd.mm.yyyy"|"yyyy-mm-dd"
# HIST_STAMPS="mm/dd/yyyy"

# Would you like to use another custom folder than $ZSH/custom?
# ZSH_CUSTOM=/path/to/new-custom-folder


# User configuration

# export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
# export MANPATH="/usr/local/man:$MANPATH"

# source $ZSH/oh-my-zsh.sh

# You may need to manually set your language environment
# export LANG=en_US.UTF-8

# Preferred editor for local and remote sessions
# if [[ -n $SSH_CONNECTION ]]; then
#   export EDITOR='vim'
# else
#   export EDITOR='mvim'
# fi

# Compilation flags
# export ARCHFLAGS="-arch x86_64"

# ssh
# export SSH_KEY_PATH="~/.ssh/dsa_id"

# Set personal aliases, overriding those provided by oh-my-zsh libs,
# plugins, and themes. Aliases can be placed here, though oh-my-zsh
# users are encouraged to define aliases within the ZSH_CUSTOM folder.
# For a full list of active aliases, run `alias`.
#
# Example aliases
# alias zshconfig="mate ~/.zshrc"
# alias ohmyzsh="mate ~/.oh-my-zsh"

# place this after nvm initialization!
# autoload -U add-zsh-hook
# load-nvmrc() {
#   local node_version="$(nvm version)"
#   local nvmrc_path="$(nvm_find_nvmrc)"

#   if [ -n "$nvmrc_path" ]; then
#     local nvmrc_node_version=$(nvm version "$(cat "${nvmrc_path}")")

#     if [ "$nvmrc_node_version" != "N/A" ] && [ "$nvmrc_node_version" != "$node_version" ]; then
#       nvm install
#     fi
#   elif [ "$node_version" != "$(nvm version default)" ]; then
#     echo "Reverting to nvm default version"
#     nvm use default
#   fi
# }
# add-zsh-hook chpwd load-nvmrc
# load-nvmrc


## Copied from .bash_profile
export EDITOR="nvim"
export USE_EDITOR=$EDITOR
export VISUAL=$EDITOR
export PATH=$HOME/bin:$PATH
# command -v rbenv &>/dev/null && eval "$(rbenv init -)"  # replaced by mise

# some more ls aliases
# alias ll='ls -alF'
# alias la='ls -A'
# alias l='ls -CF'

# Add an "alert" alias for long running commands.  Use like so:
#   sleep 10; alert
alias alert='notify-send --urgency=low -i "$([ $? = 0 ] && echo terminal || echo error)" "$(history|tail -n1|sed -e '\''s/^\s*[0-9]\+\s*//;s/[;&|]\s*alert$//'\'')"'

alias be='bundle exec'
alias tag='ctags -R -f ./.git/tags .'

alias vim='nvim'

alias ev='nvim ~/.vimrc'
alias et='nvim ~/.tmux.conf'
alias ez='nvim ~/.zshrc'
alias en='nvim ~/.config/nvim/init.lua'
alias el='nvim ~/.config/nvim/init.lua'
alias es='nvim ~/.ssh/config'

alias zshreload="source ~/.zshrc"

alias ccat='pygmentize -O bg=dark,style=colorful'

setopt inc_append_history
setopt share_history

# Preferences reload independently of plugin registration.
SPACESHIP_PROMPT_ORDER=(
  dir
  git
  ruby
  node
  exec_time
  line_sep
  char
)
[ -r "$HOME/.spaceshiprc.zsh" ] && source "$HOME/.spaceshiprc.zsh"

# Initialize once per shell. Antigen v2 clears theme hooks before rejecting a
# duplicate theme registration, so replaying these commands breaks the prompt.
# Open a new shell after changing the plugin list.
if (( ! $+functions[antigen] )) && [ -r "$HOME/antigen.zsh" ]; then
  source "$HOME/antigen.zsh"
  antigen use oh-my-zsh

  antigen bundle git
  antigen bundle command-not-found
  antigen bundle docker

  # Load bundles from external repos
  antigen bundle zsh-users/zsh-completions
  antigen bundle zsh-users/zsh-autosuggestions
  antigen bundle zsh-users/zsh-syntax-highlighting

  # Explicit filename also works with the older Antigen installed on this Mac.
  antigen theme spaceship-prompt/spaceship-prompt --loc=spaceship.zsh-theme

  antigen apply
fi

if [ -d /opt/homebrew/opt/curl/bin ]; then
  export PATH="/opt/homebrew/opt/curl/bin:$PATH"
elif [ -d /usr/local/opt/curl/bin ]; then
  export PATH="/usr/local/opt/curl/bin:$PATH"
fi

if (( $+commands[python3] )); then
  export VIRTUALENV_PYTHON="$(command -v python3)"
  export VIRTUALENVWRAPPER_PYTHON="$VIRTUALENV_PYTHON"
fi

export PATH="$HOME/.yarn/bin:$PATH"


alias rtag='ctags -R --languages=ruby --exclude=.git --exclude=log --exclude=tmp . $(bundle list --paths)'

alias docker-stop-all='docker stop $(docker ps -a -q)'
alias docker-rm-all='docker rm $(docker ps -a -q)'
alias docker-start-all='docker start $(docker ps -a -q)'

alias git10='git log --pretty=format: --name-only | sort | uniq -c | sort -rg | head -10'

# tabtab source for serverless package
# uninstall by removing these lines or running `tabtab uninstall serverless`
[[ -f "$HOME/.config/yarn/global/node_modules/tabtab/.completions/serverless.zsh" ]] && . "$HOME/.config/yarn/global/node_modules/tabtab/.completions/serverless.zsh"
# tabtab source for sls package
# uninstall by removing these lines or running `tabtab uninstall sls`
[[ -f "$HOME/.config/yarn/global/node_modules/tabtab/.completions/sls.zsh" ]] && . "$HOME/.config/yarn/global/node_modules/tabtab/.completions/sls.zsh"

alias rn-x='react-native run-ios --simulator="iPhone X"'

export ANDROID_SDK_ROOT="$HOME/Library/Android/sdk"
export ANDROID_HOME="$HOME/Library/Android/sdk"
export PATH=$PATH:$ANDROID_HOME/emulator:$ANDROID_HOME/tools:$ANDROID_HOME/tools/bin
export PATH=$PATH:$ANDROID_HOME/platform-tools

alias lint='./node_modules/.bin/eslint --fix'

alias b='buku --suggest'

alias clean-branches='git branch --merged master | grep -v "\* master" | xargs -n 1 git branch -d'

alias usb-info='system_profiler SPUSBDataType'
alias run-local='./scripts/run_local.sh'

# Which plugins would you like to load? (plugins can be found in ~/.oh-my-zsh/plugins/*)
# Custom plugins may be added to ~/.oh-my-zsh/custom/plugins/
# Example format: plugins=(rails git textmate ruby lighthouse)
# Add wisely, as too many plugins slow down shell startup.
# plugins=(git npm docker rails brew)
plugins=(git rails yarn docker)

if (( $+commands[python3] )); then
  export CLOUDSDK_PYTHON="$(command -v python3)"
fi
# The next line updates PATH for the Google Cloud SDK.
if [ -f "$HOME/work/google-cloud-sdk/path.zsh.inc" ]; then . "$HOME/work/google-cloud-sdk/path.zsh.inc"; fi

# The next line enables shell command completion for gcloud.
if [ -f "$HOME/work/google-cloud-sdk/completion.zsh.inc" ]; then . "$HOME/work/google-cloud-sdk/completion.zsh.inc"; fi

# >>> conda initialize >>>
# !! Contents within this block are managed by 'conda init' !!
# __conda_setup="$('/opt/miniconda3/bin/conda' 'shell.zsh' 'hook' 2> /dev/null)"
# if [ $? -eq 0 ]; then
#     eval "$__conda_setup"
# else
#     if [ -f "/opt/miniconda3/etc/profile.d/conda.sh" ]; then
#         . "/opt/miniconda3/etc/profile.d/conda.sh"
#     else
#         export PATH="/opt/miniconda3/bin:$PATH"
#     fi
# fi
# unset __conda_setup
# <<< conda initialize <<<


#THIS MUST BE AT THE END OF THE FILE FOR SDKMAN TO WORK!!!
export SDKMAN_DIR="$HOME/.sdkman"
[[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ]] && source "$HOME/.sdkman/bin/sdkman-init.sh"

alias rl='./scripts/run_local.sh'
alias rt='./scripts/run_tests.sh'
alias rterm='./scripts/run_terminal.sh'

# export DOCKER_BUILDKIT=0
# export COMPOSE_DOCKER_CLI_BUILD=0
export PATH="/opt/homebrew/opt/libpq/bin:$PATH"
# [[ $commands[kubectl] ]] && source <(kubectl completion zsh)

if (( $+commands[terraform] )); then
  autoload -U +X bashcompinit && bashcompinit
  complete -o nospace -C "$(command -v terraform)" terraform
fi

# nvm use default
# export NVM_LAZY_LOAD=true
# export NVM_DIR="$HOME/.nvm"
# [ -s "/opt/homebrew/opt/nvm/nvm.sh" ] && \. "/opt/homebrew/opt/nvm/nvm.sh"  # This loads nvm
# [ -s "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm" ] && \. "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm"  # This loads nvm bash_completion

# replaced by mise — nvm lazy-load removed
# export NVM_DIR="$HOME/.nvm"
# nvm() { unfunction nvm; _load_nvm; nvm "$@"; }
# _load_nvm() {
#   [ -s "/opt/homebrew/opt/nvm/nvm.sh" ] && \. "/opt/homebrew/opt/nvm/nvm.sh"
#   [ -s "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm" ] && \. "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm"
# }
# node() { unfunction node; _load_nvm; node "$@"; }
# npm() { unfunction npm; _load_nvm; npm "$@"; }

export PATH=$PATH:/usr/local/go/bin

# export PATH="${ASDF_DATA_DIR:-$HOME/.asdf}/shims:$PATH"
# fpath=(${ASDF_DATA_DIR:-$HOME/.asdf}/completions $fpath)
# autoload -Uz compinit && compinit
# . "$HOME/.asdf/asdf.sh"
# source "${XDG_CONFIG_HOME:-$HOME/.config}/asdf-direnv/zshrc"
# export PLATFORMIO_PYTHON_EXE="$(asdf where python)/bin/python"

# Secrets (KB_DATABASE_URL, GOOGLE_API_KEY, GOOGLE_TTS_KEY,
# REPLICATE_API_TOKEN, CONTEXT7_API_KEY, TYPESAFE_API_KEY) live in
# ~/.zshrc.local — see the end of this file.

if [ -x /usr/libexec/java_home ]; then
  java17_home=$(/usr/libexec/java_home -v 17 2>/dev/null)
  if [ -n "$java17_home" ]; then
    export JAVA_HOME="$java17_home"
  fi
  unset java17_home
fi
if [ -d /opt/homebrew/opt/openjdk@17/bin ]; then
  export PATH="/opt/homebrew/opt/openjdk@17/bin:$PATH"
fi
export IDF_PATH="$HOME/esp/esp-idf"

alias get_idf='. $HOME/esp/esp-idf/export.sh'

r(){ rtfm; cd "$(cat ~/.rtfm_last_dir)"; } # rtfm launcher
export PATH="$HOME/.local/bin:$PATH"
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

# bun completions
[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"

# bun
export BUN_INSTALL="$HOME/.bun"
export PATH="$BUN_INSTALL/bin:$PATH"
alias oc='ollama launch opencode'
alias codexw='codex --sandbox workspace-write --ask-for-approval on-request'

# opencode: stop reading ~/.claude/CLAUDE.md and ~/.claude/skills/ as fallbacks.
# Global rules now live at ~/.config/opencode/AGENTS.md; skills at ~/.agents/skills/.
export OPENCODE_DISABLE_CLAUDE_CODE=1

[ -r "$HOME/.elan/env" ] && source "$HOME/.elan/env"

# Activate after other runtimes have extended PATH. Installing tools belongs in
# mac_setup.sh, never in shell startup.
if (( $+commands[mise] )); then
  eval "$(mise activate zsh)"
fi

# ub — Unison batch sync for the current workspace.
# Walks up from $PWD looking for a directory whose name matches a profile in
# ~/.unison (e.g. inside ~/work/example-project/pipeline it finds ~/.unison/example-project.prf and
# runs `unison example-project -batch`). Extra args are passed through to unison.
ub() {
  local dir=$PWD profile
  while [[ -n $dir && $dir != / ]]; do
    profile=${dir:t}
    if [[ -f $HOME/.unison/$profile.prf ]]; then
      print -P "%F{cyan}→ unison $profile -batch $*%f"
      unison "$profile" -batch "$@"
      return $?
    fi
    dir=${dir:h}
  done
  print -u2 "ub: no Unison profile for $PWD (looked for ~/.unison/<dir>.prf up the tree)"
  return 1
}

# Machine-local paths, secrets and overrides stay outside the repository.
# Keep this last so shared defaults never overwrite local choices.
if [ -r "$HOME/.zshrc.local" ]; then
  source "$HOME/.zshrc.local"
fi

# https://github.com/rails/docked
# docker volume create ruby-bundle-cache
alias docked='docker run --rm -it -v ${PWD}:/rails -v ruby-bundle-cache:/bundle -p 3000:3000 ghcr.io/rails/cli'
