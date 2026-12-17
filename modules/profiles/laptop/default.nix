{
  nixfiles.profiles.laptop = {
    profile = "workstation";
    features = {
      fprint = true;
      logind = true;
      tuned = "ppd";
      upower = true;
      yubikey-lock-on-remove = true;
    };
  };
}
