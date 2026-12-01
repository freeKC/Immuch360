// Immuch360: a Samsung TV used without an Immich server (row S1 of the Plex parity table): the first screen offers it
// on a Samsung TV only, and the layout then holds the Plex page and About, without the Immich pages or a repository.
import React from 'react';
import {fireEvent, render, screen} from '@testing-library/react';
import AppLayout from './AppLayout';
import {AccountPanel} from './AccountPanel/AccountPanel';

const noop = () => {};
const panel = (onUseWithoutServer?: () => void) => (
	<AccountPanel
		mode="first-launch"
		accounts={[]}
		activeAccountId={null}
		defaultAccountId={null}
		onSwitch={noop}
		onSetDefault={noop}
		onRemove={noop}
		onAddAccount={async () => ({success: false, errorMessage: ''})}
		onUseWithoutServer={onUseWithoutServer}
	/>
);

test('the first screen offers "Use without a server" only when it is given (a Samsung TV), and calls it', () => {
	const {unmount} = render(panel());
	expect(screen.queryByText('Use without a server')).toBeNull();
	unmount();
	const chosen = jest.fn();
	render(panel(chosen));
	fireEvent.click(screen.getByText('Use without a server'));
	expect(chosen).toHaveBeenCalledTimes(1);
	expect(screen.getByText(/Plex only, without an Immich server/)).toBeTruthy();
});

test('without a server: the Plex page and About on the rail, no Photos, no repository needed', () => {
	(window as {tizen?: unknown}).tizen = {application: {}};
	try {
		render(<AppLayout serverless onOpenAccount={noop} accountLetter="+" accountGradient="#3a3e46" />);
		expect(screen.getByText('Sign in with Plex')).toBeTruthy();
		expect(screen.queryByText('Photos')).toBeNull();
		expect(screen.getByText('Network shares')).toBeTruthy();
		fireEvent.click(screen.getByText('About'));
		expect(screen.getAllByText('About').length).toBeGreaterThan(0);
	} finally {
		delete (window as {tizen?: unknown}).tizen;
	}
});
