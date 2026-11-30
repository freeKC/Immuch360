import React, {createContext, useContext} from 'react';
import type {PhotoRepository} from './PhotoRepository';

const RepositoryContext = createContext<PhotoRepository | null>(null);

interface ProviderProps {
	repository: PhotoRepository;
	children: React.ReactNode;
}

export const RepositoryProvider: React.FC<ProviderProps> = ({repository, children}) => (
	<RepositoryContext.Provider value={repository}>{children}</RepositoryContext.Provider>
);

/** Immuch360: the repository when there is one (a Samsung TV used without an Immich server has none) */
export const useOptionalRepository = (): PhotoRepository | null => useContext(RepositoryContext);

export function useRepository(): PhotoRepository {
	const repo = useContext(RepositoryContext);
	if (!repo) throw new Error('useRepository must be used within a RepositoryProvider');
	return repo;
}
