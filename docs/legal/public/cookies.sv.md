---
title: Kakor och lokal lagring
product: Altu Draw
language: sv
version: "1.4"
last_updated: 2026-12-04
path: /cookies
translation: cookies.en.md
---

# Kakor och lokal lagring

**Altu Draw** · Version 1.4 · Senast uppdaterad 4 december 2026

**Kort sagt: Altu Draw använder inga kakor (cookies) för spårning, reklam
eller analys, och inga kakor från tredje part. Vi sparar bara det som
behövs på din enhet för att tjänsten ska fungera, och därför visar vi
ingen kakbanner.**

## Vad vi sparar på din enhet, och varför

Enligt lagen om elektronisk kommunikation (9 kap. 28 §) får uppgifter
lagras på din enhet utan samtycke när det är nödvändigt för att leverera
en tjänst som du uttryckligen har begärt. Allt nedan hör till den
kategorin.

| Vad | Var | Varför | Hur länge |
|---|---|---|---|
| Pågående inloggning med Apple eller Google (webben) | Flikens sessionslagring | Ett slumpvärde som visar att inloggningen som kommer tillbaka hör till den här fliken | Tills du kommer tillbaka, högst 15 minuter, eller tills du stänger fliken |
| Inloggningssession | Webbläsarens lokala lagring (webben); iOS-nyckelringen (appen) | Håller dig inloggad så att du inte behöver en ny kod varje gång | Tills du loggar ut eller sessionen löper ut |
| Dina anteckningar, bibliotek, klistermärken och bilder, även tavlor som delats med dig | Webbläsarens IndexedDB (webben); appens lagring (iPad) | Så att tavlor öppnas snabbt och fungerar offline | Tills du loggar ut, raderar dem, rensar webbplatsdata eller tar bort appen; tavlor som delats med dig tas också bort när din åtkomst upphör |
| Ändringar som inte skickats ("utkorg") | Som ovan | Så att ändringar du gjort offline skickas när du är online igen | Tills de har skickats |
| Inställningar | Webbläsarens lokala lagring (webben); appens inställningar | Kommer ihåg dina val, t.ex. "rita bara med Pencil", och urklippet för att kopiera och klistra in mellan tavlor | Tills du ändrar dem eller rensar webbplatsdata |

Inget av detta skickas till någon annan än vår databasleverantör Supabase
i Stockholm (dina anteckningar och din session, för att hålla ditt konto
synkat), och
inget av det används för att känna igen dig mellan webbplatser.

**Säkerhetscookie vid attacker.** Vår driftleverantör Vercel sätter inga
cookies på draw.altu.se. Bara om webbplatsen utsätts för en attack kan
den visa en kort säkerhetskontroll och sätta en säkerhetscookie (`_vcrcs`)
för att skilja riktiga besökare från bottar. Cookien är nödvändig för
säkerheten, används inte för att spåra dig och upphör att gälla efter kort
tid.

## Typsnitt och annat innehåll

Webbappen hämtar inga typsnitt, skript eller bilder från andra företags
servrar när du använder den.

## Så tar du bort det

- **Webben:** logga ut och rensa sedan webbplatsdata för https://draw.altu.se i
  webbläsarens inställningar. Observera att ändringar du gjort offline och
  som inte hunnit skickas går förlorade om du rensar webbplatsdata innan
  de skickats.
- **iPad:** logga ut under Inställningar, eller ta bort appen.

Att radera lokala data raderar inte ditt konto eller anteckningarna som
finns på vår server. Använd i stället Inställningar → Konto → Radera
konto.

## Frågor

Läs vår integritetspolicy (https://draw.altu.se/privacy) eller mejla
gustav.brochmann@altu.se.
