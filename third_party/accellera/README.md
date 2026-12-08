# Accellera UVM dependency

`uvm-2020.3.2.tar.gz` is the unchanged Accellera IEEE 1800.2 UVM 2020.3.2 release previously used by this repository's pinned bootstrap. Its SHA-256 is `4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb`.

The archive contains the upstream license, notices and source. CPU14 wave three carries this exact archive to make its UVM verification reproducible when the upstream download endpoint is unavailable. `tools/bootstrap-cpu14-wave3.sh` checks the archive before extraction and checks every extracted source byte against it. CPU14's build evidence separately binds every UVM source file used in the installation. No UVM source has been modified.

Upstream release URL: <https://accellera.org/images/downloads/standards/uvm/1800.2-2020.3.2%20Release.gz>.
