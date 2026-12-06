{ inputs, ... }:
{
  _meta = {
    note = "consumes lib.metaTree";
  };
  environment.etc."meta-probe".text = inputs.self.lib.metaTree.nixos.meta-test.meta.description;
}
