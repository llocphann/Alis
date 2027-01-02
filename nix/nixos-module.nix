{ config, lib, pkgs, ... }:

let
  common = import ./module-common.nix { inherit lib pkgs; };
  cfg = config.programs.alis;
  wantedUnit = common.compositorUnit cfg.service.compositor;
in
{
  imports = [ common.optionsModule ];

  config = lib.mkIf cfg.enable {
    environment.systemPackages =
      [ cfg.package ]
      ++ lib.optional (builtins.hasAttr "quickshell" pkgs) pkgs.quickshell
      ++ lib.optional (builtins.hasAttr "kdePackages" pkgs && builtins.hasAttr "plasma-integration" pkgs.kdePackages) pkgs.kdePackages.plasma-integration
      ++ lib.optional (builtins.hasAttr "kdePackages" pkgs && builtins.hasAttr "kde-cli-tools" pkgs.kdePackages) pkgs.kdePackages.kde-cli-tools;

    environment.pathsToLink = [ "/lib/qt-6/plugins" ];

    hardware.i2c.enable = lib.mkDefault true;
    services.upower.enable = lib.mkDefault true;

    fonts.packages =
      lib.optional (cfg.package ? bundledFonts) cfg.package.bundledFonts
      ++ lib.optional (builtins.hasAttr "noto-fonts-color-emoji" pkgs) pkgs.noto-fonts-color-emoji
      ++ lib.optional (builtins.hasAttr "nerd-fonts" pkgs && builtins.hasAttr "jetbrains-mono" pkgs.nerd-fonts) pkgs.nerd-fonts.jetbrains-mono;

    systemd.user.services.alis = lib.mkIf cfg.service.enable {
      description = "Alis shell";
      wantedBy = lib.optional (wantedUnit != null) wantedUnit;
      partOf = [ "graphical-session.target" ];
      wants = [ "graphical-session-pre.target" ];
      after = [ "graphical-session-pre.target" ];
      before = [ "graphical-session.target" ];
      path = [ cfg.package ] ++ cfg.extraPackages;
      environment = common.serviceEnvironment cfg;
      unitConfig = {
        StartLimitIntervalSec = 30;
        StartLimitBurst = 3;
      };
      serviceConfig = {
        Type = "dbus";
        BusName = "org.kde.StatusNotifierWatcher";
        ExecStart = "${lib.getExe cfg.package} run --session";
        ExecStopPost = "-${lib.getExe cfg.package} cleanup-orphans";
        SuccessExitStatus = 143;
        KillMode = "process";
        KillSignal = "SIGTERM";
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 15;
        LimitCORE = 0;
        IOSchedulingPriority = 2;
      };
    };
  };
}
