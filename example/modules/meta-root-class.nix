{ ... }:
{
  # Outside the class directories, so the directory places this nowhere.
  # `_meta.class' places it on both classes without naming a host.
  _meta = {
    class = [
      "nixos"
      "darwin"
    ];
  };

  environment.variables.META_ROOT_CLASS = "both-classes";
}
