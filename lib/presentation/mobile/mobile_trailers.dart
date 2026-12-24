part of '../trailers_screen.dart';

extension _MobileTrailers on TrailersScreenState {
  Widget touchTrailers() {
    final width = (MediaQuery.sizeOf(context).width * .55).clamp(180.0, 250.0);
    return Scaffold(
      appBar: AppBar(title: const Text('Trailers')),
      body: SafeArea(
        child: restricted
            ? const Center(child: Text('Unavailable in Kids profiles'))
            : ListView.builder(
                itemCount: rows.length + 1,
                itemBuilder: (_, i) {
                  if (i == rows.length) {
                    return reminderError == null
                        ? const SizedBox.shrink()
                        : ListTile(title: Text(reminderError!));
                  }
                  return row(
                    i,
                    cardWidth: width,
                    cardHeight: lite ? 90 : width * .56 + 64,
                  );
                },
              ),
      ),
    );
  }
}
