// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useShareStrings } from "../../_lib/share/strings";
import { getApp } from "../../_lib/store/account";
import { useSharing } from "../../_lib/store/useShare";
import styles from "./share.module.css";

/**
 * On the account-deletion screen: what this account shares, which goes for
 * everyone with it (spec/collaboration.md §8). Nothing when it shares nothing.
 */
export function DeleteShared() {
  const s = useShareStrings();
  const sharing = useSharing();
  const library = getApp().account?.library;
  if (!sharing?.enabled || !library) return null;
  const shared = sharing
    .sharedOwnNodes()
    .map((id) => ({ id, item: library.get(id), people: sharing.peopleOn(id) }))
    .filter((entry) => entry.item !== null && entry.people > 0);
  if (shared.length === 0) return null;
  return (
    <div data-testid="delete-shared">
      <p>{s.deleteShared}</p>
      <ul className={styles.deleteList}>
        {shared.map(({ id, item, people }) => (
          <li key={id}>
            {item!.name} · {s.peopleCount(people, null)}
          </li>
        ))}
      </ul>
    </div>
  );
}
