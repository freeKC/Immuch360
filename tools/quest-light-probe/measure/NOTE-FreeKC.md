# Sonde lumière du Quest 3 : la note pour FreeKC

La sonde est une petite application à part, « Immuch360 light probe » (`com.aprogsys.immuch360.lightprobe`), installée à
côté de ton Immuch360 sans le toucher. Elle n'a pas d'accès réseau : ce que la caméra voit ne quitte le casque que par
`adb pull`, vers D:. Elle répond à une question avant tout changement de l'application : la caméra de passthrough du
Quest 3 donne-t-elle des images que la bibliothèque de réception de VORQALUX sait lire, depuis ta TV et depuis ton
ordinateur ?

Il y a deux versions de la sonde, identiques sauf sur un point : la fonction `horizonos.feature.HEADSET_CAMERA` est
déclarée facultative dans l'une (`optional`, ce que l'application déclarerait), obligatoire dans l'autre (`required`,
comme les exemples de Meta). Personne ne sait encore si la version facultative suffit pour que les caméras apparaissent.

## Ce qu'il te faut faire

Le but est de ne jamais mettre le casque sur la tête pendant cette étape.

1. Dire oui à l'installation de la sonde, et à la mise en veille empêchée par le signal officiel de Meta
   (`prox_close`, annulé à la fin par `automation_disable`).
2. Poser le casque sur son support, branché, face à la TV, et ne pas le porter pendant la séance.
3. Mettre la TV en mode image Jeu ou PC (sans lissage de mouvement), à 1,3 m puis à 2 m du casque.
4. Lancer l'envoi par la lumière sur la TV avec la télécommande, puis sur l'ordinateur à 40 puis 60 cm.
5. Seulement si `pm grant` est refusé : mettre le casque une fois, accepter la demande d'accès à la caméra, l'enlever.

Si Horizon affiche sa fenêtre d'application inconnue après l'installation : Fermer, jamais Restaurer.

## La règle de décision, posée avant toute mesure

* **Ça marche** si un fichier de 256 Kio ou plus est reconstruit avec le même SHA-256 en 120 s au plus, depuis la
  TV à une distance où tout son cadre est dans l'image (1,15 m ou plus pour la TV de 85 pouces), ou depuis
  l'ordinateur à 40 cm ou plus. La photo compte si elle fait au moins 256 Kio : en prendre une de 270 à 500 Ko. On
  note alors la classe de débit : une fonction de fichiers seulement au-dessus d'environ 20 Kio/s ; en dessous, les
  réglages et les petits fichiers.
* **Réglages seulement** si seul le petit fichier (environ 1 Ko, la taille des réglages scellés) est reconstruit en
  30 s au plus, depuis la TV ou l'ordinateur.
* **Non** si rien n'est reconstruit nulle part, ni en direct ni en relecture. Deux questions viendraient alors : un
  mode d'envoi « pour un casque » aux modules plus gros, et un programme plus grossier à demander à VORQALUX.
* **La TV à part** : rien du tout reçu de la TV entre 1,15 m et 1,3 m à la plus grande taille d'image, c'est non pour
  la TV, quel que soit le reste.
* Ce sont des conditions, pas des refus : des images qui n'arrivent qu'en Home passthrough (il faudrait un conseil à
  l'écran), ou seulement casque porté (toutes les preuves auraient alors besoin de toi).

La sonde applique elle-même cette règle (`mode verdict`) sur ses résumés.

## La prédiction que la sonde confirmera ou non

Calcul refait par la critique : pixels de caméra par module = focale × taille du module / distance, avec la focale
d'environ 870 px à 1280 donnée par la communauté (et 1174 px à 1728 si le champ est le même, non prouvé).

| Émetteur, distance | 1280 px | 1728 px |
| --- | --- | --- |
| TV, module 6,9 mm, 1,3 m | 4,6 | 6,2 |
| TV, 1,6 m | 3,8 | 5,1 |
| TV, 2 m | 3,0 | 4,1 |
| Ordinateur, module 3,6 mm (écran 15,6 pouces supposé), 40 cm | 7,8 | 10,6 |
| Ordinateur, 60 cm | 5,2 | 7,0 |
| Téléphone, module 0,62 mm, 25 cm | 2,2 | 2,9 |

Le cadre de la TV (168 cm) tient dans l'image à partir d'environ 1,15 m (1124 px sur 1280 à 1,3 m). Comparé aux
mesures de VORQALUX (S24+ en 1280x720 : c4:3 et c8:0 lus à 32 cm d'un portable, seulement c8:0, le plus grossier, à
64 cm),
la TV à 1,3 m paraît **peu probable à 1280 et indécise à 1728**, l'ordinateur à 40 cm plausible, le téléphone hors
de portée.

La bibliothèque ne donne pas la taille des modules qu'elle voit : le récepteur FF1 que l'application utilise n'a
ni les coins de l'écran ni la taille des cellules dans son instantané (la critique les avait lus dans un autre module
de VORQALUX, celui du profil P0). La sonde enregistre ce qu'il donne : images verrouillées, images où un bandeau est
lu, états et blocs décodés ou perdus, octets prouvés et débit. Les 4 s d'images gardées permettent de mesurer la
taille réelle d'un module sur D:, à comparer au tableau ci-dessus.

## Le déroulé (le script `measure.sh`, mené par la session principale)

0. `p0` en lecture seule avant toute installation : version d'Horizon OS, caméras (`dumpsys media.camera`),
   fonctions (`pm list features`), place libre. Si `dumpsys` ne liste aucune caméra, cela peut vouloir dire que le
   shell ne les voit pas (déjà vu sur un 3S), ou que cette version d'Horizon OS ne les donne pas encore aux
   applications (les caméras à partir de v74, Camera2 à partir de v76 : `p0` donne la version). L'inventaire de la
   sonde répond à sa place.
1. `install`, puis `grant` (HEADSET_CAMERA seule), inventaire des deux versions ; puis `grant camera` (CAMERA en plus)
   et un nouvel inventaire : quatre inventaires.
2. La matrice devant la TV à 1,3 m pendant qu'elle envoie une photo : chaque taille et cadence offertes, exposition
   automatique, compensée puis verrouillée, manuelle si la caméra le permet ; cadence réelle, images sautées,
   exposition, ce que la bibliothèque accepte.
3. La réception à la meilleure entrée : TV à 1,3 m, 1,6 m et 2 m, une photo de 270 à 500 Ko puis le fichier
   d'environ 1 Ko. À 1,3 m, une réception de plus à la plus grande taille d'image (1728x1728, ou la plus grande de
   l'inventaire) : c'est celle que lit la règle de la TV.
4. L'ordinateur à 40 cm et 60 cm : fichiers de 1 Kio, 64 Kio et 256 Kio.
5. 4 s d'images gardées par émetteur et distance, relues sur le casque à trois rythmes.
6. Une seconde activité ouverte pendant que la caméra filme, puis une autre application devant pendant 10 s : les
   images continuent-elles, reviennent-elles ?
7. Une réception de 5 minutes avec l'état thermique et le temps processeur.
8. `verdict`, `pull`, `uninstall` (les images gardées sur le casque partent avec la sonde), `awake stop`.

Chaque réception se lance avec le SHA-256 de l'original (`--es sha256`) : sans lui, le fichier n'est comparé qu'à
ce que l'émetteur annonce lui-même, ce qui ne prouve pas qu'il est identique à l'original. Après les quatre
inventaires, toutes les mesures se font dans une seule des deux versions de la sonde, une qui voit les caméras :
chacune a ses propres fichiers, et `verdict` ne lit que les siens.

Le regard sur une surimpression dans le casque passe à l'étape 3 du projet : cette sonde n'en dessine pas.

## Ce qui reste sur D:

`/mnt/d/DEV/immuch/quest-light-probe/<date>/` : les résumés, l'inventaire, le journal, et les images gardées, qui
montrent ta pièce. Elles ne vont ni dans git, ni sur GitHub, ni dans une note publique. Le script donne leur taille
totale ; c'est toi qui les effaces quand tu veux.
