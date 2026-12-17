#!/bin/bash
# ============================================================================
#  Bot Dstrib MAISONTCG
#  Scanne TOUT le catalogue Dstrib (Pokémon, Magic, Yu-Gi-Oh, Riftbound,
#  One Piece, Force of Will, accessoires, nouveautés, préco, destock, soldes),
#  lit les prix avec ton compte pro, estime la marge à la revente et pour tes
#  lives, et t'alerte sur WhatsApp (et sur ton Mac) quand ça vaut le coup.
#
#  Sur ton Mac :
#    ./dstrib-bot.sh config     identifiants Dstrib + WhatsApp (trousseau macOS)
#    ./dstrib-bot.sh            scan maintenant
#    ./dstrib-bot.sh rapport    ouvre le rapport complet
#    ./dstrib-bot.sh test-wa    envoie un message WhatsApp de test
#    ./dstrib-bot.sh restocks   alertes Pokémon des boutiques seulement
#    ./dstrib-bot.sh install / uninstall   passage auto toutes les 10 min
#  Sur GitHub : identifiants dans les variables d'environnement
#    DSTRIB_EMAIL, DSTRIB_PASS, WA_PHONE, WA_APIKEY (secrets GitHub).
# ============================================================================

HERE_DIR="$(cd "$(dirname "$0")" && pwd)"; HERE="$HERE_DIR/$(basename "$0")"
DIR="${DSTRIB_DIR:-$HOME/.dstrib-bot}"; mkdir -p "$DIR"
REGLES="${DSTRIB_REGLES:-$HERE_DIR/regles-revente.tsv}"
SERVICE="dstrib-bot"
BASE="https://www.dstrib.com"
UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
C=(curl -s --http1.1 -H "Accept-Language: fr-FR,fr;q=0.9" -A "$UA" --max-time 40)

# ---------- Réglages ---------------------------------------------------------
TVA=${TVA:-1.20}          # prix Dstrib HT -> coût réel TTC
FRAIS=${FRAIS:-0.90}      # à la revente, il te reste ~90 % du prix (frais de plateforme, envoi)
# Valeur d'un booster selon le jeu (sert aux formules N*B)
B_POKEMON_30=10.5; B_POKEMON=6.5; B_MAGIC=5; B_YUGIOH=2.5; B_RIFTBOUND=6; B_ONEPIECE=5.5; B_FOW=1.5
# Pour tes lives Pokémon : ce que tu paies d'habitude (même formules)
# Verdict revente (marge nette / coût) : TOP >= 25 %, BON >= 12 %, MOYEN >= 0, NON < 0
# -----------------------------------------------------------------------------

PAGES="jeu-9-pokemon.html jeu-6-magic-the-gathering.html jeu-15-yu-gi-oh.html jeu-51-league-of-legends-riftbound.html jeu-52-one-piece.html fabricant-19-force-of-will.html cat-7-accessoires.html nouveautes.php preco.php promotions.php cat.php?nom_promo=Soldes"
PLIST="$HOME/Library/LaunchAgents/com.maisontcg.dstrib-bot.plist"
IS_MAC=0; command -v osascript >/dev/null && IS_MAC=1

kc() { [ $IS_MAC = 1 ] && security find-generic-password -s "$SERVICE" -a "$1" -w 2>/dev/null; }

wa_send() {  # envoie un message WhatsApp via CallMeBot
  local PHONE="${WA_PHONE:-$(kc whatsapp-phone)}" KEY="${WA_APIKEY:-$(kc whatsapp-apikey)}"
  [ -z "$PHONE" ] || [ -z "$KEY" ] && return 1
  curl -s -G --max-time 30 "https://api.callmebot.com/whatsapp.php" \
    --data-urlencode "phone=$PHONE" --data-urlencode "text=$1" --data-urlencode "apikey=$KEY" -o /dev/null -w "%{http_code}" | grep -q 200
}
tg_send() {  # Telegram
  local TOK="${TG_TOKEN:-$(kc telegram-token)}" CHAT="${TG_CHAT:-$(kc telegram-chat)}"
  if [ -z "$TOK" ] || [ -z "$CHAT" ]; then echo "telegram : token=${#TOK} car., chat=${#CHAT} car." > "$DIR/tg_last.txt"; return 1; fi
  curl -s --max-time 30 "https://api.telegram.org/bot$TOK/sendMessage" --data-urlencode "chat_id=$CHAT" --data-urlencode "text=$1" --data-urlencode "disable_web_page_preview=true" -o "$DIR/tg_last.txt" -w "%{http_code}" | grep -q 200
}
ntfy_send() {  # appli ntfy
  local TOPIC="${NTFY_TOPIC:-$(kc ntfy-topic)}"
  [ -z "$TOPIC" ] && return 1
  curl -s --max-time 30 -H "Priority: high" -d "$1" "https://ntfy.sh/$TOPIC" -o /dev/null -w "%{http_code}" | grep -q 200
}
push() {  # envoie sur tous les canaux configurés
  [ -n "$DSTRIB_NO_NOTIF" ] && { printf "\n[TELEPHONE]\n%s\n" "$1"; return 0; }
  local ok=1; wa_send "$1" && ok=0; tg_send "$1" && ok=0; ntfy_send "$1" && ok=0; return $ok
}
mac_notify() { [ -z "$DSTRIB_NO_NOTIF" ] && [ $IS_MAC = 1 ] && osascript -e "display notification \"$(printf '%s' "$2" | tr -d '"\\')\" with title \"$(printf '%s' "$1" | tr -d '"\\')\" sound name \"Glass\"" 2>/dev/null; }
alerte() { mac_notify "$1" "$2"; push "$1
$2"; sleep 3; }

# ---------- Alertes Pokémon (tout, en français) dans les boutiques françaises -----------
# Source : flux RSS public de restock-collector.com (prévu pour être suivi). Une seule lecture par passage.
# Une ligne = mot(s) à trouver <TAB> prix max TTC <TAB> nom affiché. La 1re ligne qui correspond gagne.
FLUX_30ANS="${FLUX_30ANS:-https://restock-collector.com/feed/restocks/}"
PRIX_MAX_30ANS='ultra.?premium|\bupc\b	350	UPC 30 ans
dresseur d.elite|\betb\b	75	ETB 30 ans
bundle|lot de 6 boosters	50	Bundle 30 ans (6 boosters)
tripack|3 boosters	25	Tripack 30 ans (3 boosters)
duopack	16	Duopack 30 ans (2 boosters)
mini.?tin	18	Mini tin 30 ans (2 boosters)
pokebox	32	Pokébox 30 ans (4 boosters)
metamorph	62	Premium Métamorph 30 ans (8 boosters)
classeur	50	Classeur 30 ans (5 boosters)
figurine	48	Coffret figurine 30 ans (5 boosters)
nymphali|amphinobi	32	Coffret ex 30 ans (4 boosters)'
# Tout le reste du Pokémon : alerte si le prix est au plus à X % de la cote ET laisse au moins Y € après frais Whatnot
# Boutiques mal notées ou adresses douteuses : jamais d'alerte (séparer par | )
BOUTIQUES_EXCLUES='voodoo ?child|yoka.{1,2} ?fusion'
PCT_COTE=${PCT_COTE:-85}; GAIN_MINI=${GAIN_MINI:-5}
cote_de() {   # cote_de <fiche> : affiche la cote Cardmarket relevée par le site (ex. 86.12), ou rien
  curl -s -L --max-time 20 -A "bot-restock/1.0 (lecteur RSS)" "$1" | perl -0777 -ne 's{<(script|style).*?</\1>}{}gs; s{<[^>]+>}{ }g; s{&nbsp;|\xc2\xa0|\xe2\x80\xaf}{ }g; s{\s+}{ }g; if(m{Cote revente ?(\d[\d ]*,\d\d)}){ $c=$1; $c=~s{ }{}g; $c=~s{,}{.}; print $c }'
}
restocks() {
  local F="$DIR/flux.xml" VUS="$DIR/restocks_vus.txt" PREMIER=0 NBR=0 K ID PRIX MAX NOM BOUT AGE LIEN FICHE COTE CALC TITRE NOTE NL=0
  if [ -f "$FLUX_30ANS" ]; then cp "$FLUX_30ANS" "$F"
  else curl -s -L --max-time 30 -A "bot-restock/1.0 (lecteur RSS)" "$FLUX_30ANS" -o "$F"; fi
  grep -q "<item>" "$F" 2>/dev/null || { echo "$(date '+%d/%m %H:%M') flux Pokémon sans réponse"; rm -f "$F"; return 0; }
  [ -f "$VUS" ] || { PREMIER=1; : > "$VUS"; }
  PRIX_MAX_30ANS="$PRIX_MAX_30ANS" EXCLUES="$BOUTIQUES_EXCLUES" VUS="$VUS" perl -CSD -MTime::Local -MEncode -0777 -ne '
    use utf8; my %v; open my $h,"<",$ENV{VUS}; { local $/="\n"; while(my $x=<$h>){ chomp $x; $v{$x}=1 } }
    my @R=map{[split /\t/]} split /\n/, decode("UTF-8",$ENV{PRIX_MAX_30ANS});
    my %m=(Jan=>0,Feb=>1,Mar=>2,Apr=>3,May=>4,Jun=>5,Jul=>6,Aug=>7,Sep=>8,Oct=>9,Nov=>10,Dec=>11);
    sub c { my $t=shift//""; $t=~s/<!\[CDATA\[|\]\]>//g; $t=~s/&#0*39;|&#8217;|’/\x27/g; $t=~s/&#(\d+);/chr $1/ge; $t=~s/&amp;/&/g; $t=~s/&quot;/"/g; $t=~s/\s+/ /g; $t }
    while(/<item>(.*?)<\/item>/gs){ my $i=$1;
      my ($t)=$i=~/<title>(.*?)<\/title>/s; my ($id)=$i=~/<guid[^>]*>(.*?)<\/guid>/s; my ($d)=$i=~/<description>(.*?)<\/description>/s; my ($l)=$i=~/<link>(.*?)<\/link>/s;
      $t=c($t); $d=c($d); next if !$id || $v{$id}; print "VU\x1f$id\n";
      my ($px)=$t=~/ à ([\d \x{a0}\x{202f}]+,\d\d) ?€/ or next; $px=~s/[^\d,]//g; $px=~s/,/./;
      my ($nom,$b)=$t=~/^[^:]*: (.*) chez (.*) à [\d]/ or next;
      my $n=lc $nom; $n=~tr/àâäéèêëîïôöùûüç/aaaeeeeiioouuuc/;
      next unless $l=~m{/pokemon/}; next if $b=~/$ENV{EXCLUES}/i; next if $n=~/anglais|japonais|chinois|coreen|\b(en|jp|cn|kr)\b/;
      my ($age)=(99999); if($i=~/<pubDate>\w+, (\d+) (\w+) (\d+) (\d+):(\d+):(\d+)/){ $age=int((time-timegm($6,$5,$4,$1,$m{$2},$3))/60) }
      next if $age>360; my ($u)=$d=~/(https?:\/\/\S+)/; $u||=$l; my $ok=0;
      if($n=~/30 ?e? ?anniversaire|30 ans/){ for my $r (@R){ next unless $n=~/$r->[0]/; if($px<=$r->[1]){ print join("\x1f","OK",$id,$px,$r->[1],$r->[2],$b,$age,$u,$l),"\n"; $ok=1 } last } }
      print join("\x1f","VOIR",$id,$px,0,$nom,$b,$age,$u,$l),"\n" unless $ok;
    }' "$F" > "$DIR/flux.tsv" || echo "flux Pokémon : lecture impossible"
  if [ $PREMIER = 0 ]; then
    while IFS=$'\037' read -r K ID PRIX MAX NOM BOUT AGE LIEN FICHE; do
      [ "$K" = OK ] || [ "$K" = VOIR ] || continue
      COTE=""; if [ $NL -lt 25 ]; then COTE=$(cote_de "$FICHE"); NL=$((NL+1)); sleep 1; fi
      CALC=$(awk -v p="$PRIX" -v c="$COTE" -v m="$PCT_COTE" -v g="$GAIN_MINI" 'BEGIN{ if(c+0<=0){print "x 0 0"; exit} net=c*0.9244-0.32-p; pc=100*p/c; printf "%s %.0f %.0f", (pc<=m+0 && net>=g+0)?"oui":"non", net, 100-pc }')
      set -- $CALC
      [ "$K" = VOIR ] && [ "$1" != oui ] && continue
      TITRE="🔥 POKÉMON : BONNE AFFAIRE"; [ "$3" -ge 25 ] && TITRE="🚨🔥 POKÉMON : TRÈS BONNE AFFAIRE"; [ "$K" = OK ] && TITRE="🚨 POKÉMON 30 ANS EN STOCK"
      NOTE="Cote Cardmarket : inconnue"
      if [ -n "$COTE" ]; then NOTE="Cote Cardmarket : $(printf '%s' "$COTE" | tr . ,) €"
        if [ "$2" -gt 0 ]; then NOTE="$NOTE → ~$2 € de marge après frais, hors port"; else NOTE="$NOTE → pas de marge en revente scellée, intéressant surtout à ouvrir en live"; fi; fi
      [ "$K" = OK ] && NOTE="$NOTE
Ton prix max : $MAX €"
      [ "$AGE" -lt 60 ] && AGE="il y a $AGE min" || AGE="il y a $((AGE/60)) h"
      push "$TITRE
$NOM
$(printf '%s' "$PRIX" | tr . ,) € chez $BOUT
$NOTE
Repéré $AGE
👉 $LIEN
Vérifie avant de payer : vendeur, français, nombre de boosters, frais de port."
      echo "$(date '+%d/%m %H:%M')  POKEMON  $NOM  $PRIX €  $BOUT  $LIEN" >> "$DIR/historique.txt"; NBR=$((NBR+1)); sleep 1
    done < "$DIR/flux.tsv"
  fi
  awk -F'\037' '$1=="VU"{print $2}' "$DIR/flux.tsv" >> "$VUS"; tail -n 1000 "$VUS" > "$VUS.n" && mv "$VUS.n" "$VUS"
  if [ ! -f "$DIR/pokemon_v2.flag" ]; then push "✅ Alertes élargies : tout le Pokémon français sous la cote, en plus du 30 ans."; touch "$DIR/pokemon_v2.flag"; fi
  rm -f "$F" "$DIR/flux.tsv"; echo "$(date '+%d/%m %H:%M') flux Pokémon OK : $NL offre(s) comparée(s), $NBR alerte(s)"
}

case "$1" in
config)
  printf "Email du compte Dstrib : "; read -r EMAIL
  printf "Mot de passe Dstrib (il ne s'affiche pas) : "; read -rs PASS; echo
  security add-generic-password -U -s "$SERVICE" -a "$EMAIL" -w "$PASS" && echo "$EMAIL" > "$DIR/email"
  printf "Ton numéro WhatsApp, format international sans espace (ex. +33612345678), ou Entrée pour passer : "; read -r PHONE
  if [ -n "$PHONE" ]; then
    printf "Clé API CallMeBot (reçue sur WhatsApp) : "; read -r KEY
    security add-generic-password -U -s "$SERVICE" -a whatsapp-phone -w "$PHONE"
    security add-generic-password -U -s "$SERVICE" -a whatsapp-apikey -w "$KEY"
  fi
  echo "OK : enregistré dans le trousseau macOS."; exit 0;;
config-telegram)
  printf "Colle le token donné par BotFather : "; read -r TOK
  TOK=$(printf '%s' "$TOK" | tr -d ' \r\n')
  R=$(curl -s "https://api.telegram.org/bot$TOK/getMe")
  echo "$R" | grep -q '"ok":true' || { echo "Token refusé par Telegram : recopie-le depuis BotFather et recommence."; exit 1; }
  BOTNAME=$(echo "$R" | perl -ne 'print $1 if /"username":"([^"]+)"/')
  echo "Token OK (ton bot : @$BOTNAME)."
  echo "Sur Telegram, ouvre @$BOTNAME, appuie sur Démarrer et envoie-lui « salut ». J'attends ton message (2 minutes max)..."
  CHAT=""
  for i in $(seq 1 24); do
    CHAT=$(curl -s "https://api.telegram.org/bot$TOK/getUpdates" | perl -0777 -ne 'print $1 if /.*"chat":\{"id":(-?\d+)/s')
    [ -n "$CHAT" ] && break; sleep 5
  done
  if [ -z "$CHAT" ]; then echo "Je n'ai pas reçu ton message. Vérifie que tu écris bien à @$BOTNAME, puis relance ./dstrib-bot.sh config-telegram"; exit 1; fi
  echo "Message reçu !"
  security add-generic-password -U -s "$SERVICE" -a telegram-token -w "$TOK"
  security add-generic-password -U -s "$SERVICE" -a telegram-chat -w "$CHAT"
  TG_TOKEN="$TOK" TG_CHAT="$CHAT" tg_send "✅ Bot Dstrib MAISONTCG connecté ! Tu recevras ici les bonnes affaires Dstrib." && echo "OK : message de test envoyé sur Telegram. Ton numéro de discussion (TG_CHAT) est : $CHAT"
  exit 0;;
test-tel) push "✅ Bot Dstrib MAISONTCG : les alertes sur ton téléphone marchent !" && echo "Message envoyé." || echo "Échec : aucun canal configuré ou paramètres faux."; exit 0;;
rapport) open "$DIR/rapport.html"; exit 0;;
restocks) restocks; exit 0;;
install)
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/MaisonTCG-bot"
  if [ "$HERE_DIR" != "$HOME/MaisonTCG-bot" ]; then cp "$HERE" "$REGLES" "$HOME/MaisonTCG-bot/"; chmod +x "$HOME/MaisonTCG-bot/dstrib-bot.sh"; fi
  cat > "$PLIST" <<EOP
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>Label</key><string>com.maisontcg.dstrib-bot</string>
 <key>ProgramArguments</key><array><string>/bin/bash</string><string>$HOME/MaisonTCG-bot/dstrib-bot.sh</string></array>
 <key>StartInterval</key><integer>600</integer>
 <key>RunAtLoad</key><true/>
 <key>StandardOutPath</key><string>$DIR/bot.log</string>
 <key>StandardErrorPath</key><string>$DIR/bot.log</string>
</dict></plist>
EOP
  launchctl unload "$PLIST" 2>/dev/null; launchctl load "$PLIST" && echo "Installé : scan toutes les 10 minutes."
  exit 0;;
uninstall) launchctl unload "$PLIST" 2>/dev/null; rm -f "$PLIST"; echo "Passage automatique arrêté."; exit 0;;
esac

[ -f "$REGLES" ] || { echo "Fichier de règles introuvable : $REGLES"; exit 1; }
restocks   # avant Dstrib : marche même si Dstrib est en panne

# ---------- Connexion et téléchargement -----------------------------------
TMP="$DIR/tmp"; rm -rf "$TMP"; mkdir -p "$TMP"; JAR="$TMP/cookies"
echec() {  # prévient une seule fois tant que le problème dure
  echo "$(date '+%d/%m %H:%M') ERREUR : $1"
  if [ ! -f "$DIR/erreur.flag" ]; then alerte "⚠️ Bot Dstrib en panne" "$1"; touch "$DIR/erreur.flag"; fi
  exit 1
}
if [ -z "$DSTRIB_OFFLINE" ]; then
  EMAIL="${DSTRIB_EMAIL:-$(cat "$DIR/email" 2>/dev/null)}"
  PASS="${DSTRIB_PASS:-$(kc "$EMAIL")}"
  [ -z "$EMAIL" ] || [ -z "$PASS" ] && echec "Pas d'identifiants Dstrib."
  "${C[@]}" -c "$JAR" -b "$JAR" "$BASE/moncompte.php?op=login" -o /dev/null
  "${C[@]}" -c "$JAR" -b "$JAR" -L -e "$BASE/moncompte.php?op=login" -H "Origin: $BASE" "$BASE/moncompte.php?op=login_db" \
       --data-urlencode "email=$EMAIL" --data-urlencode "pass=$PASS" -o /dev/null
  unset PASS
  i=0; for P in $PAGES; do i=$((i+1)); "${C[@]}" -b "$JAR" -L "$BASE/$P" -o "$TMP/page$(printf %02d $i).html"; sleep 1; done
else
  cp "$DSTRIB_OFFLINE"/page*.html "$TMP"/; cp "$DSTRIB_OFFLINE"/woo_*.json "$TMP"/ 2>/dev/null
fi

# ---------- Autres grossistes : catalogue public via l'accès officiel WooCommerce ----------
# (autorisé par leur robots.txt ; 1 requête par page de 100 produits, avec une pause)
WOO_ECHEC=""
woo() {   # woo <code> <site>
  local p=1 n
  while [ $p -le 10 ]; do
    curl -s -A "$UA" --max-time 40 "https://$2/wp-json/wc/store/v1/products?per_page=100&page=$p" -o "$TMP/woo_$1_$p.json"
    if ! head -c 1 "$TMP/woo_$1_$p.json" 2>/dev/null | grep -q '\['; then
      rm -f "$TMP/woo_$1_$p.json"; [ $p = 1 ] && WOO_ECHEC="$WOO_ECHEC $1"; break
    fi
    n=$(grep -o '"permalink"' "$TMP/woo_$1_$p.json" | wc -l | tr -d ' ')
    [ "$n" -lt 100 ] && break
    p=$((p+1)); sleep 2
  done
}
if [ -z "$DSTRIB_OFFLINE" ]; then
  woo mania maniatcg.com
  woo dtcg www.distritcg.fr
fi

# ---------- Analyse ------------------------------------------------------------
export TVA FRAIS B_POKEMON_30 B_POKEMON B_MAGIC B_YUGIOH B_RIFTBOUND B_ONEPIECE B_FOW REGLES TMP
perl -CSD -e '
use utf8; binmode STDOUT,":utf8";
sub norm { my $t=lc shift; $t=~tr/àâäáéèêëîïíôöóùûüúçœ/aaaaeeeeiiiooouuuuco/; $t=~s/’/\x27/g; $t }
my @R; open my $r,"<:encoding(UTF-8)",$ENV{REGLES} or die;
while(<$r>){ chomp; next if /^#/ || !/\S/; my @c=split /\t/; push @R,[@c] if @c>=6 }
use JSON::PP;
sub ent { my $t=shift//""; $t=~s/&#(\d+);/chr($1)/ge; $t=~s/&#x([0-9a-f]+);/chr(hex $1)/gei;
  my %e=(amp=>"&",quot=>"\"",rsquo=>"\x27",lsquo=>"\x27",laquo=>"«",raquo=>"»",nbsp=>" ",hellip=>"…",ndash=>"–",mdash=>"—",eacute=>"é",egrave=>"è",ecirc=>"ê",agrave=>"à",acirc=>"â",ccedil=>"ç",ocirc=>"ô",ucirc=>"û",icirc=>"î",euro=>"€");
  $t=~s/&([a-z]+);/exists $e{$1}?$e{$1}:"&$1;"/ge; $t=~s/<[^>]+>//g; $t=~s/\s+/ /g; $t=~s/^\s+|\s+$//g; $t }
# Évalue un produit et écrit sa ligne. $n = titre normalisé (pour les règles), $nj = titre + catégorie (pour deviner le jeu).
# $force = type imposé (import, carte à l unité) : pas d estimation, et prio 1 pour le scellé import.
sub sortie {
  my ($id,$titre,$n,$nj,$prix,$avant,$dispo,$link,$force)=@_;
  my $jeu = $nj=~/pokemon/ ? "pokemon" : $nj=~/magic/ ? "magic" : $nj=~/yu-?gi-?oh/ ? "yugioh" : $nj=~/riftbound/ ? "riftbound" : $nj=~/one piece/ ? "onepiece" : $nj=~/force of will|alternate souls/ ? "fow" : $nj=~/dragon ball/ ? "dragonball" : "autre";
  my $a30 = ($jeu eq "pokemon" && $n=~/30\s*(e|eme|ans|th)?\s*(anniversaire|anniversary|celebration)|30 ans/) ? 1 : 0;
  my $B = {pokemon=>($a30?$ENV{B_POKEMON_30}:$ENV{B_POKEMON}),magic=>$ENV{B_MAGIC},yugioh=>$ENV{B_YUGIOH},riftbound=>$ENV{B_RIFTBOUND},onepiece=>$ENV{B_ONEPIECE},fow=>$ENV{B_FOW}}->{$jeu} // 0;
  my ($type,$val,$prio)=("non évalué","",0);
  if ($force ne "") { ($type,$val,$prio)=($force,"",($force=~/^Import/ && $n!~/peluche|figure|blind box|sleeve|toploader|classeur/)?1:0) }
  else {
    for my $R (@R) {
      my ($rj,$rx,$expr,$nd,$rt,$rp)=@$R; next unless ($rj eq $jeu || $rj eq "*"); next unless $n=~/$rx/;
      if ($expr eq "A") { next if $n=~/\d+\s*boosters?/; ($type,$val,$prio)=($rt,"",0); last }   # accessoire : suivi, pas estimé
      my $N = $n=~/(\d+)\s*boosters?/ ? $1 : $nd;
      (my $e=$expr)=~s/N/$N/g; $e=~s/B/$B/g; $e=~/^[\d.+*\-() ]+$/ or last; my $v=eval $e;
      next if ($v==0 && $n=~/\d+\s*boosters?/);
      if ($v==0) { $type="ignoré" } else { ($type,$val,$prio)=($rt,sprintf("%.0f",$v),$rp) }
      last;
    }
  }
  return if $type eq "ignoré";
  my ($cout,$marge,$pct,$verdict)=("","","","");
  if ($prix ne "") { $cout=sprintf("%.2f",$prix*$ENV{TVA}) }
  if ($cout ne "" && $val ne "") {
    $marge=sprintf("%.0f",$val*$ENV{FRAIS}-$cout); $pct=sprintf("%.0f",100*$marge/$cout);
    $verdict = $pct>=25 ? "TOP" : $pct>=12 ? "BON" : $pct>=0 ? "MOYEN" : "NON";
  } elsif ($val eq "") { $verdict="?" } else { $verdict="PRIX ?" }
  print join("\t",$id,$jeu,$titre,$type,$prix,$cout,$val,$marge,$pct,$verdict,$prio,$dispo,$avant,$link),"\n";
}
my %seen;
for my $f (sort glob("$ENV{TMP}/page*.html")) {
  open my $h,"<:encoding(UTF-8)",$f or next; local $/; my $html=<$h>;
  for my $b (split /<div class="block_produit">/, $html) {
    next unless $b =~ /<p class="titre"><a href="(produit-(\d+)-[^"]+)"[^>]*>\s*<b>(.*?)<\/b>/s;
    my ($link,$id,$titre)=("https://www.dstrib.com/$1",$2,$3); next if $seen{$id}++;
    $titre=~s/<[^>]+>//g; $titre=~s/&amp;/&/g; $titre=~s/&#039;/\x27/g; $titre=~s/&quot;/"/g; $titre=~s/\s+/ /g; $titre=~s/^\s+|\s+$//g;
    my $n=norm($titre);
    (my $txt=$b)=~s/<[^>]+>/ /g; $txt=~s/&nbsp;/ /g; $txt=~s/&euro;/€/g;
    my @p = $txt=~/(\d{1,4}(?:[ .]\d{3})*,\d{2})\s*€/g; s/[ .]//g, s/,/./ for @p;
    my $prix = @p ? $p[-1] : "";                       # dernier prix affiché = prix remisé s il y en a deux
    my $avant = @p>1 ? $p[0] : "";
    my $dispo = $txt=~/(Disponible|Rupture|Epuis\S*|Épuis\S*|Pr[eé]commande|Bient[oô]t|Indisponible|Arrivage)/i ? $1 : "?";
    sortie($id,$titre,$n,$n,$prix,$avant,$dispo,$link,"");
  }
}

# ----- ManiaTCG et DistriTCG (accès officiel WooCommerce, prix affichés TTC) -----
for my $f (sort glob("$ENV{TMP}/woo_*.json")) {
  my ($src)= $f=~/woo_([a-z]+)_\d+\.json$/ or next;
  open my $h,"<:raw",$f or next; local $/; my $j=eval{ JSON::PP::decode_json(<$h>) }; next unless ref $j eq "ARRAY";
  for my $p (@$j) {
    my $id="$src-$p->{id}"; next if $seen{$id}++;
    my $titre=ent($p->{name}); my $cat=ent(join(" / ", map { $_->{name} } @{$p->{categories}||[]}));
    my $n=norm($titre); my $nc=norm("$titre $cat");
    my $pr=$p->{prices}||{}; my $d=10**($pr->{currency_minor_unit}//2);
    my $ttc = ($pr->{price}//"") =~ /^\d+$/ && $pr->{price}>0 ? $pr->{price}/$d : "";
    my $reg = ($pr->{regular_price}//"") =~ /^\d+$/ ? $pr->{regular_price}/$d : 0;
    my $prix  = $ttc ne "" ? sprintf("%.2f",$ttc/$ENV{TVA}) : "";                 # ramené en HT pour garder les mêmes calculs
    my $avant = ($ttc ne "" && $reg>$ttc+0.001) ? sprintf("%.2f",$reg/$ENV{TVA}) : "";
    my $dispo = $p->{is_in_stock} ? "Disponible" : "Rupture";
    my $import = ($src eq "dtcg" || $nc!~/fran[c]ais/) ? 1 : 0;              # DistriTCG = tout en import ; ManiaTCG = import sauf si "Français"
    my $carte  = $nc=~/a l.unite|looses|gradee|cartes 30 ans|\bpsa\b|carte promo/ ? 1 : 0;
    my $force  = $carte ? "Carte à l\x27unité" : $import ? "Import JP/CN/KR (scellé)" : "";
    sortie($id,$titre,$n,$nc,$prix,$avant,$dispo,$p->{permalink},$force);
  }
}' > "$TMP/scan.tsv" || echec "Analyse impossible."

N=$(awk -F"\t" "\$1 ~ /^[0-9]+$/" "$TMP/scan.tsv" | wc -l | tr -d " ")   # produits Dstrib seulement
NP=$(awk -F"\t" "\$1 ~ /^[0-9]+$/ && \$5!=\"\"" "$TMP/scan.tsv" | wc -l | tr -d ' ')
[ "$N" -lt 20 ] && echec "Presque aucun produit lu ($N) : site changé ou inaccessible."
[ "$NP" = 0 ] && echec "Prix invisibles : la connexion Dstrib a échoué (mot de passe changé ?)."
if [ -f "$DIR/erreur.flag" ]; then rm -f "$DIR/erreur.flag"; alerte "✅ Bot Dstrib réparé" "Le scan remarche."; fi

# ---------- Comparaison avec le scan précédent -----------------------------
STATE="$DIR/etat.tsv"; FIRST=0; [ -s "$STATE" ] || FIRST=1; [ $FIRST = 1 ] && : > "$STATE"
# Un site qui n'a pas répondu : on garde ses produits de la fois d'avant (sinon, à son retour, tout passerait en « nouveau »)
for S in $WOO_ECHEC; do grep "^$S-" "$STATE" >> "$TMP/scan.tsv"; done
awk -F'\t' -v OFS='\037' 'function src(i){ return (i ~ /^[a-z]+-/) ? substr(i,1,index(i,"-")-1) : "dstrib" }
  NR==FNR{p[$1]=$5; d[$1]=$12; vu[src($1)]=1; next}
  { if(!(src($1) in vu)) next;      # site ajouté au bot : 1er passage en silence
    indispo = ($12 ~ /Rupture|puis|Indisponible/);
    why="";
    if(!($1 in p)) why="NOUVEAU";
    else if($5!="" && p[$1]!="" && $5+0 < p[$1]-0.001) { if(src($1)=="dstrib") why="PRIX EN BAISSE (" p[$1] " → " $5 " € HT)"; else why=sprintf("PRIX EN BAISSE (%.2f → %.2f € TTC)", p[$1]*1.2, $5*1.2) }
    else if(d[$1]!=$12 && d[$1] ~ /Rupture|puis|Indisponible/ && !indispo) why="DE RETOUR EN STOCK";
    if(why=="" || indispo) next;
    bon = ($10=="TOP" || $10=="BON");
    s = src($1);
    baisse = (why ~ /BAISSE/ && p[$1]+0>0) ? 100*(p[$1]-$5)/p[$1] : 0;          # baisse de prix en %
    remise = ($13!="" && $13+0>0 && $5!="") ? 100*($13-$5)/$13 : 0;              # promo affichée par Dstrib en %
    grosse_affaire = (baisse>=20 || remise>=30);                                 # vaut pour TOUS les produits, accessoires compris
    # ManiaTCG = boutique (prix public) : prio seulement pour les nouveautés, sinon il faut une vraie affaire
    prio = ($11==1 && (s!="mania" || why=="NOUVEAU"));
    if(prio || bon || grosse_affaire) { $1=$1; print why, $0 } }' "$STATE" "$TMP/scan.tsv" > "$TMP/alertes.tsv"

if [ $FIRST = 0 ]; then
  while IFS=$'\037' read -r WHY ID JEU TITRE TYPE PRIX COUT VAL MARGE PCT VERDICT PRIO DISPO AVANT LINK; do
    ICON="🔥"; [ "$VERDICT" = TOP ] && ICON="🚨🔥"
    TAG=""; [ "$PRIO" = 1 ] && TAG=" (prioritaire)"
    case "$ID" in mania-*) SRC=MANIATCG;; dtcg-*) SRC=DISTRITCG;; *) SRC=DSTRIB;; esac
    if [ -z "$PRIX" ]; then LIGNE_PRIX="Prix : réservé aux pros (compte $SRC nécessaire)"
    elif [ $SRC = DSTRIB ]; then LIGNE_PRIX="Prix : $PRIX € HT ($COUT € TTC)"
    else LIGNE_PRIX="Prix : $COUT € TTC"; fi
    [ -n "$AVANT" ] && [ -n "$PRIX" ] && LIGNE_PRIX="$LIGNE_PRIX au lieu de $(awk -v a="$AVANT" -v t="$TVA" -v s=$SRC 'BEGIN{ if(s=="DSTRIB") printf "%s € HT", a; else printf "%.2f € TTC", a*t }') (-$(awk -v a="$AVANT" -v p="$PRIX" 'BEGIN{printf "%.0f", 100*(a-p)/a}') %)"
    if [ -n "$MARGE" ]; then LIGNE_REV="Revente estimée : ~$VAL € → marge ~$MARGE € ($PCT %) : $VERDICT"
    elif [ "${TYPE#Import}" != "$TYPE" ]; then LIGNE_REV="Revente : import, le prix varie beaucoup selon l'extension : vérifie sur Cardmarket"; ICON="🇯🇵"
    else LIGNE_REV="Revente : pas d'estimation pour ce type de produit, vérifie sur Cardmarket / Vinted"; ICON="🏷️"; fi
    Q=$(printf "%s" "$TITRE" | perl -CSD -pe 's/^.*? - //; s/\(.*?\)//g; s/[^\w ]/ /g; s/\s+/ /g; s/^ | $//g; s/([^\w ])/sprintf("%%%02X",ord($1))/ge; utf8::encode($_); s/([\x80-\xff])/sprintf("%%%02X",ord($1))/ge; s/ /+/g')
    case "$JEU" in pokemon) G=Pokemon;; magic) G=Magic;; yugioh) G=YuGiOh;; onepiece) G=OnePiece;; riftbound) G=Riftbound;; fow) G=FoW;; dragonball) G=DragonBallSuper;; *) G=Pokemon;; esac
    MSG="$ICON $SRC : $WHY$TAG
$TITRE
$TYPE · $DISPO
$LIGNE_PRIX
$LIGNE_REV
👉 $LINK
🔎 Cardmarket : https://www.cardmarket.com/fr/$G/Products/Search?searchString=$Q"
    echo "$(date '+%d/%m %H:%M')  $WHY  $VERDICT  $TITRE  $COUT € TTC  revente ~$VAL €  $LINK" >> "$DIR/historique.txt"
    mac_notify "$ICON $SRC $VERDICT : $WHY" "$TITRE : $COUT € TTC (revente ~$VAL €)"
    push "$MSG"; sleep 3
  done < "$TMP/alertes.tsv"
fi
cp "$TMP/scan.tsv" "$STATE"

# ---------- Rapport HTML (sur le Mac) ---------------------------------------
if [ $IS_MAC = 1 ]; then
{
cat <<'EOH'
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Bot Dstrib : rapport</title><style>
body{font-family:-apple-system,Helvetica,sans-serif;margin:24px;color:#1a1a1a}h1{font-size:22px}
table{border-collapse:collapse;width:100%;font-size:13px}th,td{padding:6px 9px;border-bottom:1px solid #e5e5e5;text-align:left}
th{background:#f4f4f4;position:sticky;top:0}td.n{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
.TOP{background:#d9f7e0;font-weight:700}.BON{background:#eef9f0}.MOYEN{background:#fff8e1}.NON{color:#888}
.tag{display:inline-block;padding:2px 8px;border-radius:10px;font-size:11px;font-weight:700;background:#ddd}
.tTOP{background:#1e9e4a;color:#fff}.tBON{background:#7cc98f;color:#fff}.tMOYEN{background:#f2c94c}
p.note{color:#666;font-size:13px}</style></head><body>
EOH
echo "<h1>Bot Dstrib : $(date '+%d/%m/%Y à %H:%M') · $N produits</h1>"
echo "<p class=note>Coût = prix HT × $TVA. Marge = revente estimée × $FRAIS − coût. Estimations réglables dans regles-revente.tsv. ★ = prioritaire (alerte dès l'arrivée).</p>"
echo "<table><tr><th>Verdict</th><th>Jeu</th><th>Produit</th><th>Type</th><th>Prix HT</th><th>Coût TTC</th><th>Revente</th><th>Marge</th><th>Dispo</th></tr>"
awk -F'\t' 'BEGIN{o["TOP"]=1;o["BON"]=2;o["MOYEN"]=3;o["NON"]=4;o["PRIX ?"]=5;o["?"]=6}{print o[$10]"\t"(-$9)"\t"$0}' "$TMP/scan.tsv" | sort -t$'\t' -k1,1n -k2,2n | cut -f3- |
awk -F'\t' '{c=$10; gsub(/[^A-Z]/,"",c); s=($11==1?"★ ":""); printf "<tr class=\"%s\"><td><span class=\"tag t%s\">%s</span></td><td>%s</td><td>%s<a href=\"%s\">%s</a></td><td>%s</td><td class=n>%s</td><td class=n>%s</td><td class=n>%s</td><td class=n>%s</td><td>%s</td></tr>\n", c,c,$10,$2,s,$14,$3,$4,($5==""?"?":$5" €"),($6==""?"?":$6" €"),($7==""?"?":"~"$7" €"),($8==""?"":$8" € ("$9" %)"),$12}'
echo "</table></body></html>"
} > "$DIR/rapport.html"
fi

NA=$(grep -c . "$TMP/alertes.tsv"); [ $FIRST = 1 ] && NA=0
NT=$(awk -F'\t' '$10=="TOP"' "$TMP/scan.tsv" | wc -l | tr -d ' '); NB=$(awk -F'\t' '$10=="BON"' "$TMP/scan.tsv" | wc -l | tr -d ' ')
echo "$(date '+%d/%m %H:%M') scan OK : $N produits Dstrib + $(grep -c "^mania-" "$TMP/scan.tsv") ManiaTCG + $(grep -c "^dtcg-" "$TMP/scan.tsv") DistriTCG${WOO_ECHEC:+ (sans réponse :$WOO_ECHEC)}, $NT TOP, $NB BON, $NA alerte(s)"
[ $FIRST = 1 ] && alerte "✅ Bot Dstrib MAISONTCG prêt" "$N produits surveillés sur tout Dstrib. Tu seras prévenu ici dès qu'un produit vaut le coup ou qu'un produit prioritaire (UPC, ETB, display, boîtes…) arrive."
rm -rf "$TMP"
exit 0
