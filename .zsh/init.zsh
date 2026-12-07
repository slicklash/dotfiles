for file in ~/.zsh/rc.core/*.rc.on.zsh(.N); do
  source $file
done

for file in ~/.zsh/rc.plugins/*/*.rc.on.zsh(.N); do
  source $file
done

for file in ~/.zsh/rc.defer/*.rc.on.zsh(.N); do
  source $file
done
