_:
{
  role = "edge";
  asns = {
    chief-rs = 17408;
    he = 6939;
    tpix-rs1 = 10133;
    tpix-rs2 = 10133;
  };
  interfaces = [ "ens19" "ens20" ];
  hePrepend = 2;
  passwords = true;
  sessions = true;
  noUnrelatedPassword = true;
}
