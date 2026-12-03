// SPDX-License-Identifier: AGPL-3.0-or-later

import "server-only";

import { formatDate, formatDateTime, formatMoney, stockholm, stockholmMidnight, type Lang } from "./time";

/**
 * The two emails the server writes when Altu is the seller. The subjects are
 * fixed by docs/legal/internal/engineering-checklist.md (§H3 and §H5) and
 * must not be reworded without a matching change there.
 */

export const WITHDRAWAL_SUBJECT: Record<Lang, string> = {
  en: "We received your withdrawal",
  sv: "Vi har tagit emot att du ångrar avtalet",
};

export const renewalSubject = (lang: Lang, date: string) =>
  lang === "sv" ? `Din årsprenumeration på Altu Draw förnyas den ${date}` : `Your Altu Draw yearly subscription renews on ${date}`;

const SIGNATURE = ["Altu Group AB", "Kungsgatan 4, 411 19 Göteborg"];

export type Refund =
  /** Nothing was paid (a free trial, or a payment that never went through). */
  | { kind: "none" }
  /** Everything paid is returned. */
  | { amount: number; currency: string; kind: "full" }
  /** The days used are kept (the customer asked for an immediate start); the rest is returned. */
  | { amount: number; currency: string; kept: number; kind: "prorata"; usedDays: number }
  /** Money is owed but could not be returned automatically; it is returned by hand within 14 days. */
  | { kind: "pending" };

function refundLine(refund: Refund, lang: Lang): string {
  const money = (minor: number, currency: string) => formatMoney(minor, currency, lang);
  if (lang === "sv") {
    switch (refund.kind) {
      case "none":
        return "Du har inte betalat något, så det finns inget att betala tillbaka.";
      case "full":
        return `Vi betalar tillbaka ${money(refund.amount, refund.currency)} till samma betalsätt som du betalade med, inom 14 dagar.`;
      case "prorata":
        return (
          `Du bad att prenumerationen skulle börja direkt och betalar därför för de dagar du har använt: ` +
          `${refund.usedDays} ${refund.usedDays === 1 ? "dag" : "dagar"}, ${money(refund.kept, refund.currency)}. ` +
          `Vi betalar tillbaka ${money(refund.amount, refund.currency)} till samma betalsätt som du betalade med, inom 14 dagar.`
        );
      case "pending":
        return "Vi betalar tillbaka det du har rätt till inom 14 dagar, till samma betalsätt som du betalade med.";
    }
  }
  switch (refund.kind) {
    case "none":
      return "You have not paid anything, so there is nothing to refund.";
    case "full":
      return `We refund ${money(refund.amount, refund.currency)} to the payment method you paid with, within 14 days.`;
    case "prorata":
      return (
        `You asked for the subscription to start right away, so you pay for the days you have used: ` +
        `${refund.usedDays} ${refund.usedDays === 1 ? "day" : "days"}, ${money(refund.kept, refund.currency)}. ` +
        `We refund ${money(refund.amount, refund.currency)} to the payment method you paid with, within 14 days.`
      );
    case "pending":
      return "We refund what you are owed within 14 days, to the payment method you paid with.";
  }
}

/** The receipt sent at once when a withdrawal is received (checklist B3): states the date and time received. */
export function withdrawalReceipt(input: {
  lang: Lang;
  plan: "monthly" | "yearly";
  receivedAt: Date;
  reference: string;
  refund: Refund;
  startedAt: Date;
}): { subject: string; text: string } {
  const { lang, plan, receivedAt, reference, refund, startedAt } = input;
  const lines =
    lang === "sv"
      ? [
          "Hej,",
          "",
          "Vi har tagit emot ditt meddelande om att du ångrar avtalet om Altu Draw Plus.",
          "",
          `Mottaget: ${formatDateTime(receivedAt, lang)}`,
          `Avtal: Altu Draw Plus, ${plan === "yearly" ? "årsprenumeration" : "månadsprenumeration"}, som började ${formatDate(startedAt, lang)}`,
          `Referens: ${reference}`,
          "",
          "Prenumerationen är avslutad och förnyas inte.",
          refundLine(refund, lang),
          "",
          "Dina anteckningar finns kvar. Kontot har nu gratisplanen, och du kan alltid öppna, exportera och radera allt du har.",
          "",
          "Spara det här mejlet som kvitto på att du har ångrat avtalet. Svara på mejlet om något inte stämmer.",
          "",
          ...SIGNATURE,
        ]
      : [
          "Hello,",
          "",
          "We have received your notice that you withdraw from your contract for Altu Draw Plus.",
          "",
          `Received: ${formatDateTime(receivedAt, lang)}`,
          `Contract: Altu Draw Plus, ${plan} subscription, started ${formatDate(startedAt, lang)}`,
          `Reference: ${reference}`,
          "",
          "The subscription has ended and will not renew.",
          refundLine(refund, lang),
          "",
          "Your notes are still there. The account is now on the free plan, and you can always open, export and delete everything you have.",
          "",
          "Keep this email as your receipt of the withdrawal. Reply to it if anything looks wrong.",
          "",
          ...SIGNATURE,
        ];
  return { subject: WITHDRAWAL_SUBJECT[lang], text: lines.join("\n") };
}

/** The day before a renewal, in Swedish time: the last whole day on which cancelling still stops it. */
export function lastDayToCancel(renewsAt: Date): Date {
  const wall = stockholm(renewsAt);
  // Noon of the previous day: unambiguous whatever the daylight-saving offset.
  return new Date(stockholmMidnight(wall.year, wall.month, wall.day - 1).getTime() + 12 * 3_600_000);
}

/**
 * The reminder before a yearly renewal (checklist B5/H5): price, renewal
 * date, last day to cancel, how to cancel, and that nothing needs doing to
 * continue.
 */
export function renewalReminder(input: {
  amount: number | null;
  currency: string;
  lang: Lang;
  manageUrl: string;
  renewsAt: Date;
}): { subject: string; text: string } {
  const { amount, currency, lang, manageUrl, renewsAt } = input;
  const date = formatDate(renewsAt, lang);
  const lastDay = formatDate(lastDayToCancel(renewsAt), lang);
  const price = amount === null ? null : formatMoney(amount, currency, lang);
  const lines =
    lang === "sv"
      ? [
          "Hej,",
          "",
          `Din årsprenumeration på Altu Draw Plus förnyas automatiskt den ${date} och gäller då ett år till.`,
          "",
          ...(price ? [`Pris: ${price} per år, inklusive moms`] : []),
          `Förnyas: ${date}`,
          `Sista dag att säga upp: ${lastDay}`,
          "",
          `Vill du fortsätta behöver du inte göra något.${price ? ` Vi drar ${price} den ${date} från det betalsätt du har valt.` : ""}`,
          "",
          `Vill du inte fortsätta säger du upp senast ${lastDay}: öppna ${manageUrl} och gå till Inställningar → Prenumeration → Hantera prenumeration. Du behåller Plus fram till den ${date}, och dina anteckningar finns kvar även efter det.`,
          "",
          ...SIGNATURE,
        ]
      : [
          "Hello,",
          "",
          `Your yearly Altu Draw Plus subscription renews automatically on ${date}, for one more year.`,
          "",
          ...(price ? [`Price: ${price} per year, including VAT`] : []),
          `Renews: ${date}`,
          `Last day to cancel: ${lastDay}`,
          "",
          `If you want to continue, you do not need to do anything.${price ? ` We charge ${price} on ${date} to the payment method you chose.` : ""}`,
          "",
          `If you do not want to continue, cancel by ${lastDay}: open ${manageUrl} and go to Settings → Subscription → Manage subscription. You keep Plus until ${date}, and your notes stay after that too.`,
          "",
          ...SIGNATURE,
        ];
  return { subject: renewalSubject(lang, date), text: lines.join("\n") };
}
