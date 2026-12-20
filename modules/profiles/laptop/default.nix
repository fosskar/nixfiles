{
  nixfiles.profiles.laptop = {
    profile = "workstation";
    features = {
      fprint = true;
      power = {
        logind = true;
        tuned = "ppd";
      };
      yubikey.lock-on-remove = true;
    };
  };
}
