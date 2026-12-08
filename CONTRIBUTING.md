# Contributing

Thanks for helping. Bug reports, test results from other Ubuntu releases and hypervisors, and small focused pull requests are all welcome.

## Report a bug

Open an issue with the **Bug report** template and include:

- Ubuntu release (`lsb_release -ds`) and whether it is a VM (`systemd-detect-virt`) or a physical machine.
- The exact command you ran, including flags.
- The relevant part of `/var/log/ubuntu-server-optimizer.log`. Remove host names, IP addresses and anything private before posting.

## Change the script

1. Fork the repository and create a branch from `main`.
2. Keep the script conservative: every removal asks first, every new file is named `90-uvo-*` so `--revert` can remove it, and nothing touches SSH, firewall or networking beyond what the README lists.
3. Add a test that fails without your change, next to the existing ones:
   - `test-install.sh`: prompts, piping, apt calls and package removals.
   - `test-dns.sh`: the DNS step.
   - `test-tuning.sh`: kernel, journal, TRIM, boot wait, guest agent, zram, CPU power and `--revert`.
4. Run the same checks as CI:

   ```bash
   bash -n optimize-ubuntu-server.sh
   shellcheck -S warning optimize-ubuntu-server.sh
   bash test-install.sh && bash test-dns.sh && bash test-tuning.sh
   ```

5. Update `README.md` (what changed for users) and `ROADMAP.md` (what was done and the evidence).
6. Open a pull request that says what changed, why, and what you tested on a real machine or VM.

## Security

Do not open a public issue for a security problem. Use **Report a vulnerability** under the repository's Security tab instead.

By contributing you agree that your work is released under the [MIT License](LICENSE).
