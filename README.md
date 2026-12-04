Helper scripts for working with Euro Truck Simulator 2 and American Truck Simulator mods.

These scripts require scs_packer.exe to exist somewhere on your %PATH or its location must be manually provided with -ToolsFolder "C:\Tools" where C:\Tools is the valid location.
Available at https://modding.scssoft.com/wiki/Documentation/Tools/Game_Archive_Packer

Most scripts also require both .psm1 helper files for shared code, those are marked with § in the brief descriptions below.

They work with Powershell 5.1 or later.

---

Find-ArchiveFilename.ps1: § Searches loose files recursively when Path is a folder. It also searches the text
contents of .sui files.

Update-ManifestCompatibility.ps1: § Finds compatible_versions entries for the previous game version and updates ZIPFS or HashFS 2
archives to the configured target version. Accepts a mod folder or one .scs/.zip archive.

Repair-Traffic-Variants.ps1: § ¶ Repairs outdated variant attributes in traffic_vehicle and traffic_trailer unit definitions.
after https://gist.github.com/RainBawZ/3b590d7395c22fecfacdad91dece1270

Zipfs-Repack-Check.ps1: § Checks ZIPFS mod archives and repacks them as HashFS 2 if possible.

Repair-Traffic-Variants-HashFSv2.ps1: § ¶ Combines functionality of Repair-Traffic-Variants and Zipfs-Repack-Check into one operation

replace-sound-move.ps1: Compares two folders with vehicle .sui files and copies sound_move lines from source to destination

Update-Daytime.ps1: Updates day_in_year and related values in both games's env_data.sii files.

§ : requires the helper .psm1 from this repository scripts to function. Scripts run in test mode by default, use -ApplyFixes or -Apply or -Fix to edit archives

¶ : not covered by the Unlicense license. Copyright follows Rainbawz's implicit license
