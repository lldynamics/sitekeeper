import simd

extension AppCADCanvasController {
    func ensureSpatialIndex() -> CADSpatialIndex? {
        guard let layout = activeLayout else { return nil }
        if let cached = cachedSpatialIndex, cached.layoutId == layout.id {
            return cached.index
        }
        if indexTask != nil { return nil }
        if layout.lineCount > 2000 {
            prepareIndex(layout)
            return nil
        }
        guard let built = CADSpatialIndex(layout: layout) else { return nil }
        cachedSpatialIndex = (layout.id, built)
        return built
    }

    func prepareIndex(_ layout: CADLayoutSnapshot) {
        roomTask?.cancel()
        indexTask?.cancel()
        indexTask = nil
        guard layout.lineCount > 2000 else { return }
        let worker = Task.detached(priority: .userInitiated) { CADSpatialIndex(layout: layout) }
        indexTask = Task { [weak self] in
            let index = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, activeLayout?.id == layout.id else { return }
            indexTask = nil
            if let index { cachedSpatialIndex = (layout.id, index) }
        }
    }
}
