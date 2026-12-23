# nightsnake.users

An Ansible role to manage local users, groups, SSH keys and login/privilege
notifications on **Debian/Ubuntu** and **RHEL/Rocky/Alma/Fedora** hosts.

## Features

* Create users, per-user groups and extra groups, with fine control over shell,
  home directory and supplementary groups.
* Manage `authorized_keys`, including **SSH key rotation** (replace all keys with
  the ones in vars).
* Explicitly remove users, or **remove unknown users** — everyone with a real
  login shell that is not declared in the vars (opt-in).
* Optional **login notifications** to Telegram (with IPv6 auto-detection and an
  **email fallback**) for SSH logins and for privilege escalation (`sudo`/`su`),
  with **batching** so bursts (e.g. an ansible run) become a single message.

Sudo privileges are **not** managed by this role — use
[`weareinteractive.sudo`](https://github.com/weareinteractive/ansible-sudo) (or
your own sudoers handling) for that.

## Requirements

* Ansible-core **2.14+**.
* The `ansible.posix` collection (`ansible-galaxy collection install ansible.posix`).
* Root access — run the playbook with `become: true`.
* For notifications: an internet-facing host for Telegram; for the email
  fallback an MTA (e.g. postfix/ssmtp) must be configured so `mail` can deliver.

## Role variables

### Managed users

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `users_default` | `[]` | Users to manage (treated identically to `users`). |
| `users` | `[]` | Users to manage. |
| `users_groups` | `[]` | Extra groups to create. |
| `users_remove` | `[]` | Usernames to remove (home directory included). |

Each user entry supports the standard `ansible.builtin.user` options plus role
extras:

```yaml
users:
  - name: alice
    shell: /bin/bash                 # default: /bin/bash
    groups: [ops, sudo]              # supplementary groups (created if missing)
    append: true                     # add to existing groups instead of replacing
    homedir: /home/alice             # default: /home/<name>
    create_home: true
    ssh_key:                         # authorized_keys
      - "ssh-ed25519 AAAA..."
    ssh_key_exclusive: true          # per-user key rotation (see below)
    state: present                   # present | absent
```

The `groups` list only controls the user's *supplementary groups* (membership
in the `sudo`/`wheel` group etc.). Actual sudo *privileges* (NOPASSWD rules,
per-user sudoers entries) are not configured here — see the
[`weareinteractive.sudo`](https://github.com/weareinteractive/ansible-sudo)
role.

### SSH key handling

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `users_ssh_key_exclusive` | `false` | Global default for key rotation. |

When `ssh_key_exclusive` is true (globally via `users_ssh_key_exclusive`, or per
user via `ssh_key_exclusive`), the user's `authorized_keys` is **replaced** with
exactly the keys listed in `ssh_key` — every other key is removed. This is the
flag to set when you want to **rotate an SSH key** (drop an old/compromised key
and keep only the new one). When false (default), the listed keys are simply
added, leaving other keys intact.

### Unknown-user removal

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `users_remove_unknown` | `false` | Remove undeclared local users with a login shell. |
| `users_keep_users` | `[root]` | Users always kept, even if not in the vars. |
| `users_min_uid` | `1000` | Only users with `uid >=` this are candidates for removal. |
| `users_nologin_shells` | (see defaults) | Shells marking a service account (never removed). |

When `users_remove_unknown` is true, the role removes any local user that has a
`uid >= users_min_uid` and a real login shell, unless its name is listed in
`users`/`users_default`/`users_keep_users`. Use this to enforce a clean slate:
declare the users you want and let the role drop the old ones.

### Login notifications

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `users_notifications_enabled` | `false` | Enable login/privilege notifications. |
| `users_tg_token` | `""` | Telegram bot token. |
| `users_tg_group` | `""` | Telegram chat id, group or channel to send to. |
| `users_notification_email` | `""` | Email fallback address (mail client auto-installed). |
| `users_notification_subject_prefix` | `[login-notify]` | Subject prefix for email fallback. |
| `users_notification_batch_window` | `10` | Seconds to collect events before sending one message. |

When enabled, the role installs:

* `/usr/local/bin/tg-send.sh` — sends a message to Telegram; prefers IPv6 when
  the host has global IPv6 connectivity, falls back to IPv4, and finally to
  email (if `users_notification_email` is set).
* `/usr/local/bin/login-notify` — records an event and dispatches a **batched**
  notification (see below).
* `/etc/profile.d/login-notify.sh` — fires on interactive SSH login.
* `pam_exec` hooks in `/etc/pam.d/sudo` and `/etc/pam.d/su` — fire on privilege
  escalation.

**Batching:** each event is appended to a queue; a debounced sender drains the
queue after `users_notification_batch_window` seconds and sends everything as a
single message. Because sudo/su/ssh events during one ansible run arrive in a
short burst, they collapse into one notification instead of one per connection.

Setting `users_notifications_enabled: false` removes all hooks again.

## Example playbooks

### Basic users, groups and SSH keys

```yaml
- name: Manage users
  hosts: all
  become: true
  roles:
    - role: nightsnake.users
      vars:
        users:
          - name: alice
            shell: /bin/bash
            groups: [sudo]
            append: true
            ssh_key:
              - "ssh-ed25519 AAAA...alice"
          - name: bob
            shell: /bin/bash
        users_groups:
          - ops

    # Sudo is handled by a dedicated role:
    - role: weareinteractive.sudo
      vars:
        sudo_users:
          - name: alice
            nopasswd: true
            commands: ALL
```

### Rotate an SSH key (remove all others)

```yaml
- name: Rotate alice's SSH key
  hosts: all
  become: true
  roles:
    - role: nightsnake.users
      vars:
        users:
          - name: alice
            shell: /bin/bash
            ssh_key:
              - "ssh-ed25519 AAAA...new-key-only"
            ssh_key_exclusive: true   # every other key is removed
```

Or globally for every managed user:

```yaml
      vars:
        users_ssh_key_exclusive: true
        users:
          - name: alice
            ssh_key: ["ssh-ed25519 AAAA...new"]
          - name: bob
            ssh_key: ["ssh-ed25519 AAAA...new"]
```

### Remove users not declared in the vars

```yaml
- name: Enforce a clean slate
  hosts: all
  become: true
  roles:
    - role: nightsnake.users
      vars:
        users:
          - name: alice
            shell: /bin/bash
        users_remove_unknown: true
        users_keep_users:
          - root
          - deploy
```

### Login notifications with email fallback

```yaml
- name: Notify on logins
  hosts: all
  become: true
  roles:
    - role: nightsnake.users
      vars:
        users:
          - name: alice
            shell: /bin/bash
        users_notifications_enabled: true
        users_tg_token: "123456:AA...bot-token"
        users_tg_group: "-100123456789"
        users_notification_email: "ops@example.com"
        users_notification_batch_window: 15
```

## Behaviour notes

* A per-user group named after each user is always created, plus any groups in
  `users_groups` and any group referenced in a user's `groups` list.
* `users` and `users_default` are treated identically; they are two lists only
  for your convenience.
* Sudo privileges are **not** managed by this role. Adding a user to the
  `sudo`/`wheel` group only grants *group membership*; the actual sudoers rules
  (NOPASSWD, allowed commands, …) are left to the
  [`weareinteractive.sudo`](https://github.com/weareinteractive/ansible-sudo)
  role or your own handling.
* `users_remove` and `users_remove_unknown` remove the home directory as well
  (`remove: true`).
* Notification hooks are installed only when `users_notifications_enabled` is
  true and are removed again when it is false.

## Testing (molecule)

Three [molecule](https://ansible.readthedocs.io/projects/molecule/) scenarios
are provided, each run against Debian 12 and Rocky Linux 9 containers:

```bash
# User/group/ssh-key creation, notifications and batching
molecule test -s default

# SSH key rotation (exclusive keys)
molecule test -s rotation

# Unknown-user removal
molecule test -s remove-unknown
```

The scenarios use the Docker driver (systemd-in-container), so Docker must be
installed and the current user in the `docker` group.

## License

MIT.

## Author

Snake <snake@nixman.info>
