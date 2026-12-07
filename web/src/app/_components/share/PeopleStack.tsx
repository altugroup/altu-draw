// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useState } from "react";
import { contentBounds } from "../../_lib/board/content";
import { toBoard } from "../../_lib/board/camera";
import type { BoardEngine } from "../../_lib/board/engine/BoardEngine";
import { initials } from "../../_lib/share/logic";
import { usePresenceStrings, type PresenceStrings } from "../../_lib/share/presenceStrings";
import { useSafetyStrings } from "../../_lib/share/safetyStrings";
import type { LivePresence, Person } from "../../_lib/store/livePresence";
import { useLiveBoard as useLiveLink } from "../../_lib/store/useShare";
import { avatarStack, OVERVIEW_SIZE, overviewCamera, type View } from "../../_lib/sync/presence";
import { Smile } from "lucide-react";
import { REACTIONS, type Reaction } from "../../_lib/sync/teaching";
import { REACTION_EMOJI, useTeachingStrings } from "../../_lib/share/teachingStrings";
import type { LiveTeaching } from "../../_lib/store/liveTeaching";
import { Popover } from "../ui/Popover";
import { colourOf, inkOn, myView } from "./PresenceLayer";
import teachingStyles from "./teaching.module.css";
import { useSafety } from "./Safety";
import { ShareDialog, type ShareTarget } from "./ShareDialog";
import styles from "./presence.module.css";

/**
 * The avatar stack at the top right of a shared board (spec/collaboration.md
 * §6.1): one circle per other person on the channel, the owner first, at
 * most five and then "+n". Its menu lists everyone with their role and
 * **Go to**, opens **Where is everyone** (the overview) and **People with
 * access** (the share dialog, read-only for members).
 */

const roleText = (role: Person["role"], p: PresenceStrings) => (role === "owner" ? p.roleOwner : role === "editor" ? p.roleEditor : p.roleViewer);

function Circle({ bubble, person, testId }: { bubble?: Reaction | null; person: Person | null; testId?: string }) {
  const circle = (
    <span className={styles.avatar} data-testid={testId} style={{ background: colourOf(person?.colour), color: inkOn(colourOf(person?.colour)) }}>
      {initials(person?.name ?? "") || "?"}
    </span>
  );
  if (!bubble) return circle;
  return (
    <span className={teachingStyles.avatarWrap}>
      {circle}
      <span className={teachingStyles.bubble} data-testid="reaction-bubble" data-reaction={bubble}>
        {REACTION_EMOJI[bubble]}
      </span>
    </span>
  );
}

/**
 * The reaction button (§7.5): left of the avatar stack while the audience
 * topic is joined and teaching is on; four reactions, at most one per
 * `REACTION_MIN_MS`; this device's own shows on the button for `REACTION_MS`.
 */
function ReactButton({ teaching }: { teaching: LiveTeaching }) {
  const t = useTeachingStrings();
  const ready = Date.now() >= teaching.reactReadyAt;
  const own = teaching.ownReaction;
  return (
    <Popover
      ariaLabel={t.react}
      panelClassName={teachingStyles.reactPanel}
      title={t.react}
      trigger={
        <span className={teachingStyles.reactWrap} data-testid="react-button">
          <Smile aria-hidden="true" size={18} strokeWidth={2.6} />
          {own ? (
            <span className={teachingStyles.bubble} data-testid="own-reaction" data-reaction={own.r}>
              {REACTION_EMOJI[own.r]}
            </span>
          ) : null}
        </span>
      }
      triggerClassName={teachingStyles.reactButton}
    >
      {(close) => (
        <>
          {REACTIONS.map((r) => (
            <button
              aria-label={t.reactions[r]}
              className={teachingStyles.reaction}
              data-testid={`react-${r}`}
              disabled={!ready}
              key={r}
              onClick={() => {
                teaching.react(r);
                close();
              }}
              title={t.reactions[r]}
              type="button"
            >
              {REACTION_EMOJI[r]}
            </button>
          ))}
        </>
      )}
    </Popover>
  );
}

/** Centre this view on a board rectangle, keeping the zoom (Go to). */
function goTo(engine: BoardEngine, view: View) {
  engine.centerOn({ x: view.x + view.w / 2, y: view.y + view.h / 2 });
}

export function PeopleStack({ engine, target }: { engine: BoardEngine; target: ShareTarget }) {
  const p = usePresenceStrings();
  const t = useTeachingStrings();
  const live = useLiveLink();
  const room = live?.room ?? null;
  const teaching = live?.teaching ?? null;
  const [overview, setOverview] = useState(false);
  const [people, setPeople] = useState(false);
  const safety = useSafety();
  const ss = useSafetyStrings();
  if (!room) return people ? <ShareDialog onClose={() => setPeople(false)} target={target} /> : safety.dialogs;

  const entries = room.entries();
  const stack = avatarStack(entries, room.userId);
  const everyone = avatarStack(entries, room.userId, Number.MAX_SAFE_INTEGER).shown;
  if (everyone.length === 0) return people ? <ShareDialog onClose={() => setPeople(false)} target={target} /> : safety.dialogs;

  // A bubble beyond the five avatars shown goes on the "+n" circle (§7.5).
  const bubbleOf = (userId: string) => teaching?.bubbles.get(userId)?.r ?? null;
  const hidden = everyone.filter((userId) => !stack.shown.includes(userId));
  const moreBubble = hidden.map(bubbleOf).find((r) => r !== null) ?? null;

  return (
    <>
      {teaching?.canReact ? <ReactButton teaching={teaching} /> : null}
      <Popover
        ariaLabel={p.peopleHere}
        panelClassName={styles.menu}
        title={p.peopleHere}
        trigger={
          <span className={styles.stack} data-count={everyone.length} data-testid="presence-avatars">
            {stack.shown.map((userId) => (
              <Circle bubble={bubbleOf(userId)} key={userId} person={room.person(userId)} testId="presence-avatar" />
            ))}
            {stack.more > 0 ? (
              <span className={teachingStyles.avatarWrap}>
                <span className={styles.more} data-testid="presence-more" title={p.moreTitle(stack.more)}>
                  {p.more(stack.more)}
                </span>
                {moreBubble ? (
                  <span className={teachingStyles.bubble} data-testid="reaction-bubble" data-reaction={moreBubble}>
                    {REACTION_EMOJI[moreBubble]}
                  </span>
                ) : null}
              </span>
            ) : null}
          </span>
        }
        triggerClassName={styles.stackButton}
      >
        {(close) => (
          <div data-testid="presence-menu">
            {everyone.map((userId) => {
              const person = room.person(userId);
              const view = room.viewOf(userId);
              return (
                <div className={styles.person} data-testid="presence-person" key={userId}>
                  <Circle person={person} />
                  <span className={styles.who}>
                    <span className={styles.name}>{person?.name || p.someone}</span>
                    <span className={styles.role}>{person ? roleText(person.role, p) : ""}</span>
                  </span>
                  <button
                    className={styles.menuButton}
                    data-testid="presence-go-to"
                    disabled={!view}
                    onClick={() => {
                      if (view) goTo(engine, view);
                      close();
                    }}
                    title={view ? undefined : p.noView}
                    type="button"
                  >
                    {p.goTo}
                  </button>
                  {teaching?.on && person && person.role !== "viewer" ? (
                    <button
                      className={styles.menuButton}
                      data-testid="presence-follow"
                      onClick={() => {
                        teaching.follow(userId);
                        close();
                      }}
                      type="button"
                    >
                      {t.follow}
                    </button>
                  ) : null}
                  {/* Report and block (collaboration §13). */}
                  <button
                    className={styles.menuButton}
                    data-testid="presence-report"
                    onClick={() => {
                      close();
                      safety.report({ boardId: target.id, kind: "user", name: person?.name || p.someone, userId });
                    }}
                    type="button"
                  >
                    {ss.reportUser}
                  </button>
                  <button
                    className={styles.menuButton}
                    data-testid="presence-block"
                    onClick={() => {
                      close();
                      safety.block({ name: person?.name || p.someone, userId });
                    }}
                    type="button"
                  >
                    {ss.blockUser}
                  </button>
                </div>
              );
            })}
            <div className={styles.separator} />
            {teaching?.canLead && teaching.others > 0 ? (
              <button
                className={styles.menuItem}
                data-testid="presence-bring-everyone"
                onClick={() => {
                  const view = myView(engine);
                  if (view) teaching.summon(view);
                  close();
                }}
                type="button"
              >
                {t.bringEveryone}
              </button>
            ) : null}
            <button
              className={styles.menuItem}
              data-testid="presence-where"
              onClick={() => {
                setOverview(true);
                close();
              }}
              type="button"
            >
              {p.whereIsEveryone}
            </button>
            <button
              className={styles.menuItem}
              data-testid="presence-people-with-access"
              onClick={() => {
                setPeople(true);
                close();
              }}
              type="button"
            >
              {p.peopleWithAccess}
            </button>
          </div>
        )}
      </Popover>
      {overview ? <Overview engine={engine} onClose={() => setOverview(false)} room={room} /> : null}
      {people ? <ShareDialog onClose={() => setPeople(false)} target={target} /> : null}
      {safety.dialogs}
    </>
  );
}

/**
 * "Where is everyone" (§6.1): a 160 × 120 px map of the board's content and
 * everyone's last view, this one included; a tap centres this view there.
 */
function Overview({ engine, onClose, room }: { engine: BoardEngine; onClose: () => void; room: LivePresence }) {
  const p = usePresenceStrings();
  const views = new Map<string, View>();
  for (const cursor of room.allCursors()) views.set(cursor.userId, room.viewOf(cursor.userId)!);
  const mine = myView(engine);
  const content = contentBounds(engine.board);
  const all = [...views.values(), ...(mine ? [mine] : [])];
  const map = overviewCamera(content, all);
  const { height, width } = OVERVIEW_SIZE;
  const rect = (view: View) =>
    map ? { height: view.h * map.zoom, width: view.w * map.zoom, x: view.x * map.zoom + map.x, y: view.y * map.zoom + map.y } : null;
  return (
    <div className={styles.overview} data-board-ui="" data-palm-guard="" data-testid="presence-overview" role="dialog" aria-label={p.whereIsEveryone}>
      <div className={styles.overviewHead}>
        <span>{p.whereIsEveryone}</span>
        <button className={styles.menuButton} onClick={onClose} type="button">
          {p.close}
        </button>
      </div>
      <svg
        className={styles.map}
        height={height}
        onClick={(event) => {
          if (!map) return;
          const box = event.currentTarget.getBoundingClientRect();
          engine.centerOn(toBoard(map, { x: event.clientX - box.left, y: event.clientY - box.top }));
        }}
        viewBox={`0 0 ${width} ${height}`}
        width={width}
      >
        {content && map ? (
          <rect
            fill="rgba(23, 28, 56, 0.18)"
            height={(content.maxY - content.minY) * map.zoom}
            width={(content.maxX - content.minX) * map.zoom}
            x={content.minX * map.zoom + map.x}
            y={content.minY * map.zoom + map.y}
          />
        ) : null}
        {[...views].map(([userId, view]) => {
          const r = rect(view);
          return r ? <rect fill="none" key={userId} stroke={colourOf(room.person(userId)?.colour)} strokeWidth={1.5} {...r} /> : null;
        })}
        {mine && rect(mine) ? <rect fill="none" stroke="#171c38" strokeDasharray="3 2" strokeWidth={1} {...rect(mine)!} /> : null}
      </svg>
      <p>{p.overviewHint}</p>
    </div>
  );
}
