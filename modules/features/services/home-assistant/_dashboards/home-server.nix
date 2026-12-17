{ localDomain, ... }:
{
  strategy = {
    type = "iframe";
    url = "https://home.${localDomain}";
  };
}
