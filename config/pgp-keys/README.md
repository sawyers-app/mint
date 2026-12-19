# AmRRON public PGP keys

These three public keys are copied unchanged from AmRRON's own setup scripts
(https://gitlab.com/amrron/setup-scripts, folder `Files/pgp-keys`, commit 31c421c),
where AmRRON publishes them for its members. Public keys are meant to be shared.

| File here | AmRRON's file name | Key | Full fingerprint |
|---|---|---|---|
| amrron-actual-ecc.asc | AmRRON Actual (ECC)_0x50612239_public.asc | AmRRON Actual (ECC) | 77F888F3524F00C75FF9F91A8D518D7A50612239 |
| ga-sc-eastern-actual.asc | GA-SC-Eastern_Actual.asc | GA-SC Eastern_Actual | F50815552E08C167A1DE438DA42814D4794AE373 |
| western-actual.asc | Western_Actual_0xF3511842_public.asc | Western_Actual (expires 2027-06-18) | 746B4CCADD91BC56B13CBEEC3BE272DAF3511842 |

The installer (`amrron-keys` in apps.sh) refuses any file here whose key does not
match its fingerprint above, and checks each key again after adding it.
If AmRRON publishes a new key, replace the file and update the fingerprint in apps.sh.
