if status is-interactive
    # Commands to run in interactive sessions can go here
set -g fish_greeting ""
fastfetch
oh-my-posh init fish --config ~/dotfiles/marcduiker.omp.json | source
end
