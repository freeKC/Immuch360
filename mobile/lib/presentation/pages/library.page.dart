import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/store.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/user.model.dart';
import 'package:immich_mobile/extensions/asyncvalue_extensions.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/pages/network/network_shares.page.dart';
import 'package:immich_mobile/presentation/pages/network/plex_films_library.page.dart';
import 'package:immich_mobile/presentation/widgets/drone/drone_card.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/local_album_thumbnail.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/presentation/widgets/light_receive/light_receive_card.widget.dart';
import 'package:immich_mobile/presentation/widgets/people/partner_user_avatar.widget.dart';
import 'package:immich_mobile/presentation/widgets/settings_file/settings_file_card.widget.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_focusable.widget.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/device_features.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/memory.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/infrastructure/user.provider.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/providers/network/network_sources.provider.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:immich_mobile/widgets/common/immich_sliver_app_bar.dart';
import 'package:immich_mobile/widgets/map/map_thumbnail.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

@RoutePage()
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: CustomScrollView(
        slivers: [
          ImmichSliverAppBar(snap: false, floating: false, pinned: true, showUploadButton: false),
          LibraryActionButtonGrid(),
          _CollectionCards(),
          _QuickAccessButtonList(),
        ],
      ),
    );
  }
}

/// The shortcut buttons at the top of the Library tab: favorites, 360° photos and videos, archive, shared links, trash.
/// Without a server only the 360° one is left, the others list server assets.
@visibleForTesting
class LibraryActionButtonGrid extends ConsumerWidget {
  const LibraryActionButtonGrid({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTrashEnable = ref.watch(serverInfoProvider.select((state) => state.serverFeatures.trash));
    final hasServer = ref.watch(hasServerProvider);

    final panoramaButton = _ActionButton(
      icon: Icons.threesixty_rounded,
      onTap: () => context.pushRoute(const Panorama360Route()),
      label: context.t.library_360,
      // The first item of the page for a remote control: the 360° media are what the app is about
      autofocus: ref.watch(tvModeProvider),
    );

    // The films of the Plex servers (lot A1 of the films study), when the app has one; the rail of a TV has no Films
    // entry, this button is the way there
    final hasPlex = ref.watch(
      networkSourcesProvider.select((sources) => sources.any((source) => source.type == NetworkSourceType.plex)),
    );
    final filmsButton = hasPlex
        ? _ActionButton(
            key: const Key('library_plex_films'),
            icon: Icons.movie_outlined,
            onTap: () => unawaited(openPlexFilms(context, ref)),
            label: context.t.plex_films_button,
          )
        : null;

    if (!hasServer) {
      return SliverPadding(
        padding: const EdgeInsets.only(left: 16, top: 16, right: 16, bottom: 12),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              panoramaButton,
              if (filmsButton != null) ...[const SizedBox(width: 8), filmsButton],
            ],
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.only(left: 16, top: 16, right: 16, bottom: 12),
      sliver: SliverToBoxAdapter(
        child: Column(
          children: [
            Row(
              children: [
                _ActionButton(
                  icon: Icons.favorite_outline_rounded,
                  onTap: () => context.pushRoute(const FavoriteRoute()),
                  label: context.t.favorites,
                ),
                const SizedBox(width: 8),
                panoramaButton,
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _ActionButton(
                  icon: Icons.archive_outlined,
                  onTap: () => context.pushRoute(const ArchiveRoute()),
                  label: context.t.archived,
                ),
                const SizedBox(width: 8),
                _ActionButton(
                  icon: Icons.link_outlined,
                  onTap: () => context.pushRoute(const SharedLinkRoute()),
                  label: context.t.shared_links,
                ),
              ],
            ),
            if (isTrashEnable || filmsButton != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  if (isTrashEnable)
                    _ActionButton(
                      icon: Icons.delete_outline_rounded,
                      onTap: () => context.pushRoute(const TrashRoute()),
                      label: context.t.trash,
                    ),
                  if (isTrashEnable && filmsButton != null) const SizedBox(width: 8),
                  ?filmsButton,
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.label,
    this.autofocus = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String label;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: FilledButton.icon(
        autofocus: autofocus,
        onPressed: onTap,
        label: Padding(
          padding: const EdgeInsets.only(left: 4.0),
          child: Text(label, style: TextStyle(color: context.colorScheme.onSurface, fontSize: 15)),
        ),
        style: FilledButton.styleFrom(
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          backgroundColor: context.colorScheme.surfaceContainerLow,
          alignment: Alignment.centerLeft,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(Radius.circular(25)),
            side: BorderSide(color: context.colorScheme.onSurface.withAlpha(10), width: 1),
          ),
        ),
        icon: Icon(icon, color: context.primaryColor),
      ),
    );
  }
}

/// The collection cards. Each is a RemoteFocusable: the remote of a TV reaches it, and OK opens it.
class _CollectionCards extends ConsumerWidget {
  const _CollectionCards();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // People, places and memories come from the server; the device albums and the network shares do not
    final hasServer = ref.watch(hasServerProvider);
    // The map of the places is gesture only, and its links open a web browser: not on a TV, and maplibre_gl has no
    // desktop implementation (deviceFeaturesProvider)
    final hasMaps = ref.watch(deviceFeaturesProvider.select((features) => features.maps));

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverToBoxAdapter(
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (hasServer) const _PeopleCollectionCard(),
            if (hasServer && hasMaps) const _PlacesCollectionCard(),
            const _LocalAlbumsCollectionCard(),
            const _NetworkSharesCollectionCard(),
            // The DJI functions have a place of their own, not under Network shares: hidden on iOS, a computer, and
            // when both DJI settings are off; a TV watches a phone's relay there
            if (ref.watch(droneCardProvider) != DroneCardTarget.none) const DroneCollectionCard(),
            // Export and restore of the settings file beside Drone (FreeKC, 22 November 2026), on every device that can
            // save or open one; Settings keeps its entry
            if (ref.watch(settingsFileCardProvider)) const SettingsFileCollectionCard(),
            // Receive by light, where it is offered: an Android phone or tablet with a camera, in a build with the light
            // transfer (lightReceiveOfferedProvider)
            if (ref.watch(lightReceiveOfferedProvider)) const LightReceiveCollectionCard(),
            if (hasServer) const _MemoriesCollectionCard(),
          ],
        ),
      ),
    );
  }
}

class _PeopleCollectionCard extends ConsumerWidget {
  const _PeopleCollectionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(Store.people.all());

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth > 600;
        final widthFactor = isTablet ? 0.25 : 0.5;
        final size = context.width * widthFactor - 20.0;

        return RemoteFocusable(
          onTap: () => context.pushRoute(const PeopleCollectionRoute()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: size,
                width: size,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.all(Radius.circular(20)),
                  gradient: LinearGradient(
                    colors: [context.colorScheme.primary.withAlpha(30), context.colorScheme.primary.withAlpha(25)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: people.widgetWhen(
                  onLoading: () => const Center(child: CircularProgressIndicator()),
                  onData: (people) {
                    return GridView.count(
                      crossAxisCount: 2,
                      padding: const EdgeInsets.all(12),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      physics: const NeverScrollableScrollPhysics(),
                      children: people.take(4).map((person) {
                        return CircleAvatar(
                          backgroundImage: RemoteImageProvider(
                            url: getFaceThumbnailUrl(person.id, updatedAt: person.updatedAt),
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  context.t.people,
                  style: context.textTheme.titleSmall?.copyWith(
                    color: context.colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PlacesCollectionCard extends StatelessWidget {
  const _PlacesCollectionCard();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth > 600;
        final widthFactor = isTablet ? 0.25 : 0.5;
        final size = context.width * widthFactor - 20.0;

        return RemoteFocusable(
          onTap: () => context.pushRoute(PlaceRoute(currentLocation: null)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: size,
                width: size,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.all(Radius.circular(20)),
                    color: context.colorScheme.secondaryContainer.withAlpha(100),
                  ),
                  child: IgnorePointer(
                    child: MapThumbnail(
                      zoom: 8,
                      centre: const LatLng(21.44950, -157.91959),
                      showAttribution: false,
                      themeMode: context.isDarkTheme ? ThemeMode.dark : ThemeMode.light,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  context.t.places,
                  style: context.textTheme.titleSmall?.copyWith(
                    color: context.colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LocalAlbumsCollectionCard extends ConsumerWidget {
  const _LocalAlbumsCollectionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(localAlbumProvider);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth > 600;
        final widthFactor = isTablet ? 0.25 : 0.5;
        final size = context.width * widthFactor - 20.0;

        return RemoteFocusable(
          onTap: () => context.pushRoute(const LocalAlbumsRoute()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: size,
                width: size,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.all(Radius.circular(20)),
                    gradient: LinearGradient(
                      colors: [context.colorScheme.primary.withAlpha(30), context.colorScheme.primary.withAlpha(25)],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                  child: GridView.count(
                    crossAxisCount: 2,
                    padding: const EdgeInsets.all(12),
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    physics: const NeverScrollableScrollPhysics(),
                    children: albums.when(
                      data: (data) {
                        return data.take(4).map((album) {
                          return LocalAlbumThumbnail(albumId: album.id);
                        }).toList();
                      },
                      error: (error, _) {
                        return [Center(child: Text(context.t.error_saving_image(error: error.toString())))];
                      },
                      loading: () {
                        return [const Center(child: CircularProgressIndicator())];
                      },
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  CurrentPlatform.isDesktop ? context.t.on_this_computer : context.t.on_this_device,
                  style: context.textTheme.titleSmall?.copyWith(
                    color: context.colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The network shares (SMB and WebDAV): up to four of them by name, or a network icon while there is none
class _NetworkSharesCollectionCard extends ConsumerWidget {
  const _NetworkSharesCollectionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(networkSourcesProvider);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth > 600;
        final widthFactor = isTablet ? 0.25 : 0.5;
        final size = context.width * widthFactor - 20.0;

        return RemoteFocusable(
          onTap: () => context.pushRoute(const NetworkSharesRoute()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: size,
                width: size,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.all(Radius.circular(20)),
                    gradient: LinearGradient(
                      colors: [context.colorScheme.primary.withAlpha(30), context.colorScheme.primary.withAlpha(25)],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                  child: sources.isEmpty
                      ? Center(
                          child: Icon(Icons.lan_outlined, size: size / 3, color: context.primaryColor),
                        )
                      : GridView.count(
                          crossAxisCount: 2,
                          padding: const EdgeInsets.all(12),
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          physics: const NeverScrollableScrollPhysics(),
                          children: sources.take(4).map((source) {
                            return DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: const BorderRadius.all(Radius.circular(10)),
                                color: context.colorScheme.surfaceContainerLow,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(networkSourceIcon(source.type), color: context.primaryColor),
                                    const SizedBox(height: 4),
                                    Text(
                                      source.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  context.t.network_shares,
                  style: context.textTheme.titleSmall?.copyWith(
                    color: context.colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MemoriesCollectionCard extends ConsumerWidget {
  const _MemoriesCollectionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memories = ref.watch(allMemoriesProvider(false));

    return LayoutBuilder(
      builder: (context, constraints) {
        final isTablet = constraints.maxWidth > 600;
        final widthFactor = isTablet ? 0.25 : 0.5;
        final size = context.width * widthFactor - 20.0;

        return RemoteFocusable(
          onTap: () => context.pushRoute(const MemoryListRoute()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: size,
                width: size,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.all(Radius.circular(20)),
                  gradient: LinearGradient(
                    colors: [context.colorScheme.primary.withAlpha(30), context.colorScheme.primary.withAlpha(25)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: memories.widgetWhen(
                  onLoading: () => const Center(child: CircularProgressIndicator()),
                  onData: (memories) {
                    return GridView.count(
                      crossAxisCount: 2,
                      padding: const EdgeInsets.all(12),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      physics: const NeverScrollableScrollPhysics(),
                      children: memories.take(4).map((memory) {
                        return ClipRRect(
                          borderRadius: const BorderRadius.all(Radius.circular(10)),
                          child: Thumbnail.remote(
                            remoteId: memory.assets[0].id,
                            thumbhash: memory.assets[0].thumbHash ?? "",
                            fit: BoxFit.cover,
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  context.t.memories,
                  style: context.textTheme.titleSmall?.copyWith(
                    color: context.colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

@visibleForTesting
final sharedWithPartnerProvider = StreamProvider.autoDispose<Iterable<Partner>>((ref) {
  final currentUser = ref.watch(currentUserProvider);
  if (currentUser == null) {
    // TODO: Refactor with a route guard to avoid this check in every provider
    return const .empty();
  }

  return ref.watch(partnerServiceProvider).search(currentUser.id, .sharedWith);
});

class _QuickAccessItem {
  final Widget leading;
  final String title;
  final VoidCallback onTap;
  final EdgeInsetsGeometry? contentPadding;

  const _QuickAccessItem({required this.leading, required this.title, required this.onTap, this.contentPadding});
}

class _QuickAccessButtonList extends ConsumerWidget {
  const _QuickAccessButtonList();

  static const _tileRadius = 20.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Folders, the locked folder and the partners all live on the server: without one, the way to connect one
    if (!ref.watch(hasServerProvider)) {
      return const _ConnectServerEntry();
    }

    final partnerSharedWithAsync = ref.watch(sharedWithPartnerProvider);
    final partners = partnerSharedWithAsync.valueOrNull ?? [];

    final items = [
      _QuickAccessItem(
        leading: const Icon(Icons.folder_outlined, size: 26),
        title: context.t.folders,
        onTap: () => context.pushRoute(FolderRoute()),
      ),
      _QuickAccessItem(
        leading: const Icon(Icons.lock_outline_rounded, size: 26),
        title: context.t.locked_folder,
        onTap: () => context.pushRoute(const LockedFolderRoute()),
      ),
      _QuickAccessItem(
        leading: const Icon(Icons.group_outlined, size: 26),
        title: context.t.partners,
        onTap: () => context.pushRoute(const PartnerRoute()),
      ),
      for (final partner in partners)
        _QuickAccessItem(
          contentPadding: const EdgeInsets.only(left: 12.0, right: 18.0),
          leading: PartnerUserAvatar(userId: partner.id, name: partner.name),
          title: context.t.partner_list_user_photos(user: partner.name),
          onTap: () => context.pushRoute(PartnerDetailRoute(partner: partner)),
        ),
    ];

    return SliverPadding(
      padding: const EdgeInsets.only(left: 16, top: 12, right: 16, bottom: 32),
      sliver: SliverToBoxAdapter(
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: context.colorScheme.onSurface.withAlpha(10), width: 1),
            borderRadius: const BorderRadius.all(Radius.circular(_tileRadius)),
            gradient: LinearGradient(
              colors: [
                context.colorScheme.primary.withAlpha(10),
                context.colorScheme.primary.withAlpha(15),
                context.colorScheme.primary.withAlpha(20),
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final isFirst = index == 0;
              final isLast = index == items.length - 1;
              return ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(isFirst ? _tileRadius : 0),
                    topRight: Radius.circular(isFirst ? _tileRadius : 0),
                    bottomLeft: Radius.circular(isLast ? _tileRadius : 0),
                    bottomRight: Radius.circular(isLast ? _tileRadius : 0),
                  ),
                ),
                contentPadding: item.contentPadding,
                leading: item.leading,
                title: Text(item.title, style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w500)),
                onTap: item.onTap,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// In a session without a server, where the server's quick access entries would be: the login form, as Settings and
/// the menu of the app bar offer it
class _ConnectServerEntry extends StatelessWidget {
  const _ConnectServerEntry();

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.only(left: 16, top: 12, right: 16, bottom: 32),
      sliver: SliverToBoxAdapter(
        // A Material rather than a coloured box, so that the tile's ink and focus show on it
        child: Material(
          color: context.colorScheme.primary.withAlpha(15),
          shape: RoundedRectangleBorder(
            side: BorderSide(color: context.colorScheme.onSurface.withAlpha(10)),
            borderRadius: const BorderRadius.all(Radius.circular(20)),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: const Key('library_connect_server'),
            leading: const Icon(Icons.login_rounded, size: 26),
            title: Text(
              context.t.welcome_server_title,
              style: context.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w500),
            ),
            subtitle: Text(context.t.local_session_connect_server_subtitle),
            onTap: () => context.pushRoute(const LoginRoute()),
          ),
        ),
      ),
    );
  }
}
