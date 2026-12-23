// WPF loads XAML through shared caches that are not safe on several threads at once.
[assembly: CollectionBehavior(DisableTestParallelization = true)]
